import 'dart:convert';
import 'dart:io' show InternetAddress;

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
    'mieru': {'username', 'password', 'protocol', 'udp'},
    'ssh': {'username', 'password', 'host-key', 'private-key', 'udp'},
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
    },
  };

  final _types = <String>{};
  final _vless = <(String, String?)>{};

  void add(String type, Map<String, dynamic> options) {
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
      if (!fields.contains(key)) throw invalid;
      final valid = switch (key) {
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
            options['udp'] != true &&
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
            user == password &&
            !tooLong('username', 127) &&
            !tooLong('password', 127) &&
            options.containsKey('client-cert') ==
                options.containsKey('client-key') &&
            (user || options.containsKey('client-key')),
      _ => false,
    };
    if (!valid) throw invalid;
    _types.add(type);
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

  void _addVless(Map<String, dynamic> options) {
    final flow = options['flow'] ?? '';
    final encoding = options['packet-encoding'];
    if (flow == '' && encoding == null) return;
    if (flow is! String ||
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
        options['tls'] == false ||
        (flow.isNotEmpty &&
            ((options['network'] ?? 'tcp') != 'tcp' ||
                (options['transport'] ?? 'tcp') != 'tcp' ||
                (encoding != null && encoding != 'xudp')))) {
      throw const FormatException('Invalid VLESS flow or packet encoding');
    }
    _vless.add((flow, encoding as String?));
  }

  bool get isNotEmpty => _types.isNotEmpty || _vless.isNotEmpty;

  Iterable<Map<String, dynamic>> probes() sync* {
    var index = 0;
    Map<String, dynamic> endpoint(String type, Map<String, Object> options) => {
      'outbound_type': type,
      'tag': 'probe-${index++}',
      'server': 'probe.invalid',
      'port': 443,
      'options': jsonEncode(options),
    };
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
    for (final (flow, encoding) in _vless) {
      yield endpoint('vless', {
        'uuid': '00112233-4455-4677-8899-aabbccddeeff',
        'tls': true,
        if (flow.isNotEmpty) 'flow': flow,
        'packet-encoding': ?encoding,
      });
    }
  }
}
