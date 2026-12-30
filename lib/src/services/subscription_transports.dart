import 'dart:convert';
import 'dart:io' show InternetAddress;

/// Only the ordinal is safe to carry out of the import isolate.
final class InvalidVlessNode extends FormatException {
  final int number;
  const InvalidVlessNode(this.number) : super('Invalid VLESS node');
}

/// Checks transport options before a profile is stored. The native checks use
/// one synthetic endpoint per variant, independent of the number of proxies.
final class SubscriptionTransports {
  static const _fields = {
    'anytls': {
      'password',
      'tls',
      'security',
      'sni',
      'servername',
      'server-name',
      'server_name',
      'skip-cert-verify',
      'alpn',
      'fingerprint',
      'udp',
      'udp-over-tcp',
      'udp-over-tcp-version',
      'idle-session-check-interval',
      'idle-session-timeout',
      'min-idle-session',
    },
    'gost-relay': {'username', 'password', 'tls', 'sni', 'udp', 'nodelay'},
    'mieru': {
      'username',
      'password',
      'protocol',
      'udp',
      'low-entropy-mode',
      'low-entropy-rotation',
    },
    'ssh': {
      'username',
      'password',
      'host-key',
      'private-key',
      'udp',
      'udp-tunnel-ipv4',
      'udp-tunnel-ipv6',
      'udp-tunnel-unit',
      'udp-tunnel-mtu',
    },
    'shadowquic': {'username', 'password', 'sni', 'server-name', 'udp'},
    'openvpn': {
      'proto',
      'sni',
      'mtu',
      'username',
      'password',
      'client-cert',
      'client-key',
      'ca-cert',
      'skip-cert-verify',
      'tls-auth',
      'tls-crypt',
      'auth',
      'key-direction',
    },
  };

  final _types = <String>{};
  final _advanced = <String, Map<String, Object>>{};
  final _vless = <(String, String?, bool, String?)>{};

  void add(String type, Map<String, dynamic> options) {
    if (type == 'tsubasa') {
      _advanced[type] = {
        'ip': '10.1.0.2',
        'ipv6': 'fd01::2',
        'password': 'probe',
      };
      return;
    }
    if (type == 'anyconnect') {
      _advanced[type] = {'cookie': 'probe'};
      return;
    }
    if (type == 'globalprotect') {
      _advanced[type] = {'username': 'probe', 'authcookie': 'probe'};
      return;
    }
    if (type == 'rematch') {
      _advanced[type] = {'target-rematch-name': 'probe'};
      return;
    }
    if (type == 'shadowsocks') {
      final cipher = (options['cipher'] ?? options['method']) as String?;
      if (cipher != null && cipher.toLowerCase().startsWith('2022-')) {
        _advanced[type] = {
          'cipher': '2022-blake3-aes-128-gcm',
          'password': 'AQEBAQEBAQEBAQEBAQEBAQ==',
        };
      }
      return;
    }
    if (type == 'wireguard') {
      const extras = {
        'ipv6',
        'amnezia-wg-option',
        'reserved',
        'remote-dns-resolve',
      };
      if (extras.any(options.containsKey)) {
        final probe = _advanced.putIfAbsent(
          type,
          () => {
            'private-key': 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=',
            'public-key': 'AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=',
            'ip': '10.1.0.2/32',
          },
        );
        if (options.containsKey('ipv6')) probe['ipv6'] = '2001:db8::2/128';
        if (options.containsKey('amnezia-wg-option')) {
          probe['amnezia-wg-option'] = <String, int>{};
          probe.remove('reserved');
        } else if (options.containsKey('reserved') &&
            !probe.containsKey('amnezia-wg-option')) {
          probe['reserved'] = [1, 2, 3];
        }
        if (options['remote-dns-resolve'] == true) {
          probe['remote-dns-resolve'] = true;
          probe['dns'] = ['10.1.0.1'];
        }
      }
      return;
    }
    if (type == 'sstp' && options.containsKey('ipv6-address')) {
      _advanced[type] = {
        'username': 'probe',
        'password': 'probe',
        'auth': 'pap',
        'ipv6-address': 'link-local',
        'mtu': 1400,
      };
      return;
    }
    if (type == 'snell' && options['version'] == 6) {
      _advanced[type] = {'psk': 'probe', 'version': 6};
      return;
    }
    if (type == 'sudoku') {
      _advanced['sudoku'] = {'key': '01${'00' * 31}'};
      return;
    }
    if (type == 'naive' &&
        (options['quic'] == true ||
            (options['alpn'] as List?)?.first == 'h3')) {
      _advanced['naive'] = {'quic': true};
      return;
    }
    if (type == 'shadowtls' && const {'1', '2'}.contains(options['version'])) {
      _advanced['shadowtls-${options['version']}'] = {
        'version': options['version'] as String,
        'sni': 'probe.invalid',
        if (options['version'] == '2') 'password': 'probe',
      };
      return;
    }
    if (type == 'vless') {
      _addVless(options);
      return;
    }
    if (type == 'tuic' && options.containsKey('token')) {
      _types.add(type);
      return;
    }
    final fields = _fields[type];
    if (fields == null) return;
    const invalid = FormatException('Invalid transport options');
    for (final MapEntry(:key, :value) in options.entries) {
      if (key == 'icon') continue;
      if (!fields.contains(key)) throw invalid;
      final valid = switch (key) {
        'low-entropy-mode' =>
          value is int && const {0, 32, 40, 48, 56}.contains(value),
        'low-entropy-rotation' =>
          value is int &&
              value >= -15 &&
              value <= 15 &&
              (options['low-entropy-mode'] ?? 0) != 0,
        'udp-tunnel-unit' => value is int && value >= 0 && value <= 0x7ffffffd,
        'udp-tunnel-mtu' =>
          value is int &&
              value >= (options.containsKey('udp-tunnel-ipv6') ? 1280 : 576) &&
              value <= 9000,
        'udp-tunnel-ipv4' || 'udp-tunnel-ipv6' =>
          value is String && validAddress(value, key.endsWith('6') ? 16 : 4),
        'tls' || 'udp' || 'udp-over-tcp' || 'nodelay' => value is bool,
        'skip-cert-verify' => value == false,
        'udp-over-tcp-version' => value is int && (value == 1 || value == 2),
        'min-idle-session' => value is int && value >= 0 && value <= 32,
        'idle-session-check-interval' ||
        'idle-session-timeout' => value is int && value >= 1 && value <= 86400,
        'mtu' => value is int && value >= 576 && value <= 1500,
        'alpn' =>
          value is List &&
              value.every(
                (v) =>
                    v is String && RegExp(r'^[\x21-\x7e]{1,255}$').hasMatch(v),
              ),
        'private-key' =>
          value is String &&
              value.trimLeft().startsWith(
                '-----BEGIN OPENSSH PRIVATE KEY-----',
              ),
        'client-cert' || 'client-key' || 'ca-cert' =>
          value is String && value.trimLeft().startsWith('-----BEGIN '),
        'tls-auth' || 'tls-crypt' => value is String && value.isNotEmpty,
        'key-direction' =>
          (value is int || value is String) &&
              const {0, 1, '0', '1'}.contains(value),
        'auth' =>
          value is String &&
              const {
                'SHA1',
                'SHA256',
                'SHA384',
                'SHA512',
              }.contains(value.toUpperCase()),
        _ =>
          value is String &&
              value.isNotEmpty &&
              !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value),
      };
      if (!valid) throw invalid;
    }
    final names = const [
      'sni',
      'server-name',
      'servername',
      'server_name',
    ].where(options.containsKey);
    if (names.length > 1) throw invalid;
    final String? sni = names.isEmpty ? null : options[names.first];
    if (sni != null && RegExp(r'\s').hasMatch(sni)) throw invalid;
    final user = options.containsKey('username');
    final password = options.containsKey('password');
    bool tooLong(String field, int max) =>
        options.containsKey(field) && utf8.encode(options[field]).length > max;
    final valid = switch (type) {
      'anytls' =>
        password &&
            options['tls'] != false &&
            (options['security'] ?? 'tls') == 'tls' &&
            !(options['udp'] == false && options['udp-over-tcp'] == true) &&
            (!options.containsKey('udp-over-tcp-version') ||
                (options['udp'] != false && options['udp-over-tcp'] != false)),
      'gost-relay' =>
        user == password &&
            !tooLong('username', 255) &&
            !tooLong('password', 255) &&
            (sni == null || options['tls'] == true),
      'mieru' =>
        user &&
            password &&
            (options['protocol'] ?? 'tcp').toLowerCase() == 'tcp',
      'ssh' =>
        user &&
            !tooLong('username', 255) &&
            !tooLong('password', 4096) &&
            password != options.containsKey('private-key') &&
            (options['udp'] == true
                ? options.containsKey('udp-tunnel-ipv4') ||
                      options.containsKey('udp-tunnel-ipv6')
                : !options.keys.any((k) => k.startsWith('udp-tunnel-'))) &&
            _validPin(options['host-key']),
      'shadowquic' =>
        user &&
            password &&
            sni != null &&
            InternetAddress.tryParse(sni) == null &&
            sni.length <= 253 &&
            sni
                .split('.')
                .every(
                  (s) =>
                      RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$')
                          .hasMatch(s),
                ),
      'openvpn' =>
        const {'tcp', 'udp'}.contains(options['proto'] ?? 'tcp') &&
            !(options.containsKey('tls-auth') &&
                options.containsKey('tls-crypt')) &&
            (!(options.containsKey('auth') ||
                    options.containsKey('key-direction')) ||
                options.containsKey('tls-auth')) &&
            user == password &&
            !tooLong('username', 127) &&
            !tooLong('password', 127) &&
            options.containsKey('client-cert') ==
                options.containsKey('client-key') &&
            (user || options.containsKey('client-key')),
      _ => false,
    };
    if (!valid) throw invalid;
    if (type == 'openvpn' &&
        (options.containsKey('tls-auth') || options.containsKey('tls-crypt'))) {
      final key = options.containsKey('tls-auth') ? 'tls-auth' : 'tls-crypt';
      _advanced['openvpn-$key'] = {
        'username': 'probe',
        'password': 'probe',
        key:
            '-----BEGIN OpenVPN Static key V1-----\n${'01' * 256}\n'
            '-----END OpenVPN Static key V1-----\n',
      };
    } else if (type == 'ssh' && options['udp'] == true) {
      _advanced['ssh'] = {
        'username': 'probe',
        'password': 'probe',
        'host-key': 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        'udp': true,
        'udp-tunnel-ipv4': '10.0.0.2',
      };
    } else if (type == 'mieru' && options.containsKey('low-entropy-mode')) {
      _advanced['mieru'] = {
        'username': 'probe',
        'password': 'probe',
        'low-entropy-mode': 32,
      };
    } else {
      _types.add(type);
    }
  }

  static bool validAddress(String text, int size) {
    final ip = InternetAddress.tryParse(text);
    return ip != null &&
        !text.contains('%') &&
        ip.rawAddress.length == size &&
        !ip.isLoopback &&
        !ip.isMulticast &&
        !ip.isLinkLocal &&
        ip.rawAddress.any((b) => b != 0) &&
        !(size == 4 && ip.rawAddress.every((b) => b == 255));
  }

  static bool _validPin(String? value) {
    if (value == null || value.length > 4096) return false;
    final pin = value.trim();
    if (pin.startsWith('SHA256:')) {
      return RegExp(r'^SHA256:[A-Za-z0-9+/]{43}=?$').hasMatch(pin);
    }
    final parts = pin.split(RegExp(r'\s+'));
    if (parts.length < 2 || parts.first != 'ssh-ed25519') return false;
    try {
      final blob = base64Decode(parts[1]);
      return blob.length == 51 &&
          ascii.decode(blob.sublist(0, 19)) ==
              '\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20';
    } on FormatException {
      return false;
    }
  }

  static final uuid = RegExp(
    r'^(?:[0-9a-f]{32}|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})$',
    caseSensitive: false,
  );
  static final _hexKey = RegExp(r'^[0-9a-fA-F]{64}$');
  static final _base64Key = RegExp(
    r'^(?:[a-zA-Z0-9_-]{43}|[a-zA-Z0-9+/]{43})=?$',
  );
  static final _shortId = RegExp(r'^(?:[a-fA-F0-9]{2}){0,8}$');
  static final _label = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$',
  );
  static final _protocol = RegExp(r'^[\x21-\x7e]{1,255}$');

  static void normalizeReality(Map<String, dynamic> options) {
    const invalid = FormatException('Invalid REALITY parameters');
    final key = options['public-key'];
    final sid = options.containsKey('short-id') ? options['short-id'] : '';
    if (key is! String ||
        sid is! String ||
        !_shortId.hasMatch(sid) ||
        (options['tls'] ?? true) != true) {
      throw invalid;
    }
    if (_hexKey.hasMatch(key)) return;
    if (!_base64Key.hasMatch(key)) throw invalid;
    // Match the native decoder, including canonical trailing bits and both
    // standard and URL-safe alphabets, with or without the final padding.
    final normalized = base64.normalize(key);
    if (base64Encode(base64Decode(normalized)) != normalized) throw invalid;
    // Released 0.4.9 accepts standard Base64. Keep the source untouched and
    // send the same 32 bytes to both released and newer native libraries.
    options['public-key'] = normalized;
  }

  void _addVless(Map<String, dynamic> options) {
    final flow = options['flow'] ?? '';
    final encoding = options['packet-encoding'];
    final reality = options['security'] == 'reality';
    if (!reality &&
        (options.containsKey('public-key') ||
            options.containsKey('short-id'))) {
      throw const FormatException('REALITY parameters require REALITY');
    }
    if (flow == '' && encoding == null && !reality) return;
    final id = options['uuid'];
    final names = const [
      'sni',
      'server-name',
      'servername',
      'server_name',
    ].where(options.containsKey);
    if (id is! String ||
        !uuid.hasMatch(id) ||
        names.length > 1 ||
        (names.isNotEmpty && !_serverName(options[names.first]))) {
      throw const FormatException('Invalid VLESS identity or server name');
    }
    final fingerprint = options['fingerprint'];
    final transport = options['transport'];
    final alpn = options['alpn'];
    if (flow is! String ||
        (options.containsKey('alpn') &&
            (alpn is! List ||
                alpn.isEmpty ||
                alpn.any(
                  (value) => value is! String || !_protocol.hasMatch(value),
                ))) ||
        (options.containsKey('skip-cert-verify') &&
            options['skip-cert-verify'] is! bool) ||
        const {
          'mldsa65-verify',
          'mldsa65_verify',
          'pqv',
          'packet_encoding',
          'xudp',
          'mux',
          'smux',
          'multiplex',
        }.any(options.containsKey) ||
        !const {null, 'tls', 'reality'}.contains(options['security']) ||
        !const {null, '', 'none'}.contains(options['encryption']) ||
        !const {
          null,
          'off',
          'none',
          'chrome',
          'chromium',
          'randomized',
          'random',
        }.contains(fingerprint) ||
        !const {
          '',
          'xtls-rprx-vision',
          'xtls-rprx-vision-udp443',
        }.contains(flow) ||
        !const {
          null,
          '',
          'none',
          'plain',
          'packetaddr',
          'xudp',
        }.contains(encoding) ||
        (options.containsKey('tls') && options['tls'] != true) ||
        (options.containsKey('udp') && options['udp'] is! bool) ||
        (options.containsKey('packet-encoding') && encoding == null) ||
        (options.containsKey('flow') && options['flow'] == null) ||
        (options.containsKey('network') && options.containsKey('transport')) ||
        (flow.isNotEmpty &&
            (!_rawTcp(options, transport) ||
                (encoding != null && encoding != 'xudp')))) {
      throw const FormatException('Invalid VLESS flow or packet encoding');
    }
    _vless.add((flow, encoding as String?, reality, fingerprint as String?));
  }

  static bool _serverName(Object? name) {
    if (name is! String || name.isEmpty || name.length > 254) return false;
    if (name.contains(':')) {
      final ip = name.startsWith('[') && name.endsWith(']')
          ? name.substring(1, name.length - 1)
          : name;
      return !ip.contains('%') && InternetAddress.tryParse(ip) != null;
    }
    final host = name.endsWith('.') ? name.substring(0, name.length - 1) : name;
    return host.split('.').every(_label.hasMatch);
  }

  static bool _rawTcp(Map<String, dynamic> options, Object? transport) {
    if (const {
      'ws-opts',
      'grpc-opts',
      'h2-opts',
      'xhttp-opts',
      'httpupgrade-opts',
    }.any(options.containsKey)) {
      return false;
    }
    if (transport is Map) {
      return transport.length == 1 &&
          const {'tcp', 'raw'}.contains(transport['type']);
    }
    return (!options.containsKey('transport') || transport == 'tcp') &&
        (!options.containsKey('network') || options['network'] == 'tcp');
  }

  bool get isNotEmpty =>
      _types.isNotEmpty || _vless.isNotEmpty || _advanced.isNotEmpty;

  Iterable<Map<String, dynamic>> probes() sync* {
    var index = 0;
    Map<String, dynamic> endpoint(String type, Map<String, Object> options) => {
      'outbound_type': type,
      'tag': 'probe-${index++}',
      if (type != 'rematch') ...{'server': 'probe.invalid', 'port': 443},
      'options': jsonEncode(options),
    };
    for (final entry in _advanced.entries) {
      yield endpoint(entry.key.split('-').first, entry.value);
    }
    for (final type in _types) {
      if (type == 'tuic') {
        yield endpoint(type, {'version': 4, 'token': 'probe'});
        continue;
      }
      yield endpoint(type, {
        if (type != 'anytls') 'username': 'probe',
        'password': 'probe',
        if (type == 'ssh')
          'host-key': 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        if (type == 'shadowquic') 'sni': 'probe.invalid',
      });
    }
    for (final (flow, encoding, reality, fingerprint) in _vless) {
      yield endpoint('vless', {
        'uuid': '00112233-4455-4677-8899-aabbccddeeff',
        'tls': true,
        if (reality) ...{
          'security': 'reality',
          'public-key': '0900000000000000000000000000000000000000000000000000000000000000',
          'short-id': 'abcd',
          'sni': 'probe.invalid',
        },
        'fingerprint': ?fingerprint,
        if (flow.isNotEmpty) 'flow': flow,
        'packet-encoding': ?encoding,
      });
    }
  }
}
