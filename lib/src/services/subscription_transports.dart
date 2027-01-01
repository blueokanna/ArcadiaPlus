import 'dart:convert';
import 'dart:io' show InternetAddress;

/// Never propagate a parser message, option value or URI out of the isolate.
enum VlessIssue {
  endpoint,
  uuid,
  publicKey,
  shortId,
  serverName,
  fingerprint,
  security,
  transport,
  flow,
  encoding,
  multiplex,
  options,
}

final class VlessOptionError extends FormatException {
  final VlessIssue issue;
  const VlessOptionError(this.issue) : super('Invalid VLESS option');
}

final class InvalidVlessNode extends FormatException {
  final int number;
  final VlessIssue issue;
  const InvalidVlessNode(this.number, [this.issue = VlessIssue.options])
    : super('Invalid VLESS node');

  factory InvalidVlessNode.from(int number, FormatException error) =>
      InvalidVlessNode(
        number,
        error is VlessOptionError ? error.issue : VlessIssue.options,
      );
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
      validateVless(options, probes: this);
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
        'skip-cert-verify' =>
          value == false || type == 'anytls' && value == true,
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
        'tls-auth' || 'tls-crypt' => value is String && _staticKey(value),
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

  static bool _staticKey(String text) {
    if (text.length > 262144) return false;
    final lines = const LineSplitter()
        .convert(text)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && !s.startsWith('#'))
        .toList();
    if (lines.length < 3 ||
        lines.first != '-----BEGIN OpenVPN Static key V1-----' ||
        lines.last != '-----END OpenVPN Static key V1-----') {
      return false;
    }
    final hex = lines.getRange(1, lines.length - 1).join();
    return RegExp(r'^[a-fA-F0-9]{512}$').hasMatch(hex);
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

  // Xray calls HTTP/2 "http" in URIs and inline transports. The same
  // spelling in a Clash network field means TCP with an HTTP header.
  static String streamKind(String network, {bool xray = false}) =>
      switch (network.toLowerCase()) {
        '' when xray => 'tcp',
        'tcp' || 'raw' => 'tcp',
        'ws' || 'websocket' => 'ws',
        'httpupgrade' || 'http-upgrade' => 'httpupgrade',
        'grpc' || 'gun' => 'grpc',
        'http' when xray => 'h2',
        'http2' || 'h2' => 'h2',
        'xhttp' || 'splithttp' => 'xhttp',
        _ => throw const VlessOptionError(VlessIssue.transport),
      };

  /// Translate only inert panel defaults. Active features must be supported
  /// by the wire protocol or fail validation before replacing a profile.
  static void normalizeVless(Map<String, dynamic> options) {
    if (options.containsKey('alterId') &&
            !const {0, '0'}.contains(options.remove('alterId')) ||
        options.containsKey('cipher') &&
            !const {'auto', 'none', ''}.contains(options.remove('cipher'))) {
      throw const VlessOptionError(VlessIssue.options);
    }
    if (options['flow'] == null) options.remove('flow');
    if (options.containsKey('short-id')) options['short-id'] ??= '';
    if (options['sni'] case final String sni) {
      if (options['servername'] case final String alias) {
        if (sni.toLowerCase() != alias.toLowerCase()) {
          throw const VlessOptionError(VlessIssue.serverName);
        }
        options.remove('servername');
      }
    }
    for (final (key, encoding) in [
      ('xudp', 'xudp'),
      ('packet-addr', 'packetaddr'),
    ]) {
      if (!options.containsKey(key)) continue;
      final enabled = options.remove(key);
      if (enabled is! bool ||
          (enabled && options.containsKey('packet-encoding'))) {
        throw const VlessOptionError(VlessIssue.encoding);
      }
      if (enabled) options['packet-encoding'] = encoding;
    }
    for (final key in ['mux', 'smux', 'multiplex']) {
      if (!options.containsKey(key)) continue;
      final value = options.remove(key);
      if (value != false && !(value is Map && value['enabled'] == false)) {
        throw const VlessOptionError(VlessIssue.multiplex);
      }
    }
  }

  static void normalizeStream(Map<String, dynamic> options) {
    const invalid = VlessOptionError(VlessIssue.transport);
    var network = options['network'];
    if (network is String) network = network.toLowerCase();
    if (network == null || network == 'raw' || network == 'tcp') {
      for (final key in ['tcp-opts', 'raw-opts']) {
        if (!options.containsKey(key)) continue;
        final raw = options.remove(key);
        if (raw is! Map || raw.isNotEmpty) throw invalid;
      }
    }
    if (network == 'gun') {
      network = options['network'] = 'grpc';
      if (options.containsKey('gun-opts')) {
        if (options.containsKey('grpc-opts')) throw invalid;
        options['grpc-opts'] = options.remove('gun-opts');
      }
    }
    if (network == 'ws' || network == 'websocket') {
      final ws = options['ws-opts'];
      const upgradeKey = 'v2ray-http-upgrade';
      const earlyKey = 'v2ray-http-upgrade-fast-open';
      if (ws is Map &&
          (ws.containsKey(upgradeKey) || ws.containsKey(earlyKey))) {
        final copy = Map<String, dynamic>.from(ws);
        final upgrade = copy.containsKey(upgradeKey)
            ? copy.remove(upgradeKey)
            : false;
        // Keep the engine's verified 101 handshake even when a panel asks
        // the client to start writing before the response arrives.
        final early = copy.containsKey(earlyKey)
            ? copy.remove(earlyKey)
            : false;
        if (upgrade is! bool ||
            early is! bool ||
            (early && !upgrade) ||
            options.containsKey('httpupgrade-opts')) {
          throw invalid;
        }
        options.remove('ws-opts');
        if (upgrade) network = options['network'] = 'httpupgrade';
        options[upgrade ? 'httpupgrade-opts' : 'ws-opts'] = copy;
      }
    }
    if (options['alpn'] case final String csv) {
      if (csv.isEmpty) {
        options.remove('alpn');
      } else {
        options['alpn'] = csv.split(',').map((s) => s.trim()).toList();
      }
    }
    final required = switch (network) {
      'ws' || 'websocket' || 'httpupgrade' || 'http-upgrade' => 'http/1.1',
      'grpc' || 'xhttp' || 'splithttp' || 'h2' || 'http2' => 'h2',
      _ => null,
    };
    final alpn = options['alpn'];
    if (required != null && alpn != null) {
      if (alpn is! List ||
          !alpn.contains(required) ||
          !(alpn.length == 1 ||
              alpn.length == 2 &&
                  alpn.contains('h2') &&
                  alpn.contains('http/1.1'))) {
        throw invalid;
      }
      options['alpn'] = [required];
    }
  }

  static void normalizeReality(Map<String, dynamic> options) {
    const invalid = VlessOptionError(VlessIssue.publicKey);
    final key = options['public-key'];
    final sid = options.containsKey('short-id') ? options['short-id'] : '';
    if (sid is! String || !_shortId.hasMatch(sid)) {
      throw const VlessOptionError(VlessIssue.shortId);
    }
    if ((options['tls'] ?? true) != true) {
      throw const VlessOptionError(VlessIssue.security);
    }
    if (key is! String) throw invalid;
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

  static final _decimalPort = RegExp(r'^[0-9]+$');

  static void validateVlessEndpoint(Object? server, Object? value) {
    final port = switch (value) {
      int n => n,
      String s when _decimalPort.hasMatch(s) => int.tryParse(s, radix: 10),
      _ => null,
    };
    if (!_serverName(server) || port == null || port < 1 || port > 65535) {
      throw const VlessOptionError(VlessIssue.endpoint);
    }
  }

  static void validateVless(
    Map<String, dynamic> options, {
    SubscriptionTransports? probes,
  }) {
    final flow = options['flow'] ?? '';
    final encoding = options['packet-encoding'];
    final reality = options['security'] == 'reality';
    if (!reality &&
        (options.containsKey('public-key') ||
            options.containsKey('short-id'))) {
      throw const VlessOptionError(VlessIssue.security);
    }
    final id = options['uuid'];
    final names = const [
      'sni',
      'server-name',
      'servername',
      'server_name',
    ].where(options.containsKey);
    if (id is! String || !uuid.hasMatch(id)) {
      throw const VlessOptionError(VlessIssue.uuid);
    }
    if (names.length > 1 ||
        (names.isNotEmpty && !_serverName(options[names.first]))) {
      throw const VlessOptionError(VlessIssue.serverName);
    }
    final fingerprint = options['fingerprint'];
    final transport = options['transport'];
    final alpn = options['alpn'];
    final selected = transport is Map
        ? transport['type']
        : transport ?? options['network'] ?? 'tcp';
    if (selected is! String ||
        selected.isEmpty ||
        (options.containsKey('network') && options['network'] == null) ||
        (options.containsKey('transport') && transport == null) ||
        (options.containsKey('network') && options.containsKey('transport'))) {
      throw const VlessOptionError(VlessIssue.transport);
    }
    final kind = streamKind(selected, xray: transport is Map);
    if (transport is Map && kind == 'tcp' && transport.length != 1) {
      throw const VlessOptionError(VlessIssue.transport);
    }
    for (final key in [
      'ws-opts',
      'httpupgrade-opts',
      'grpc-opts',
      'h2-opts',
      'xhttp-opts',
    ]) {
      if (options.containsKey(key) &&
          (transport is Map || key != '$kind-opts' || options[key] is! Map)) {
        throw const VlessOptionError(VlessIssue.transport);
      }
    }
    if (!const {
      null,
      'off',
      'none',
      'chrome',
      'chromium',
      'ios',
      'randomized',
      'random',
    }.contains(fingerprint)) {
      throw const VlessOptionError(VlessIssue.fingerprint);
    }
    if (const {'mux', 'smux', 'multiplex'}.any(options.containsKey)) {
      throw const VlessOptionError(VlessIssue.multiplex);
    }
    // The synthetic probe intentionally omits real destinations, identities
    // and option values. Reject fields outside the native VLESS schema here.
    if (probes != null &&
        options.keys.any(
          (key) => !const {
            'icon',
            'uuid',
            'flow',
            'packet-encoding',
            'network',
            'transport',
            'xhttp-opts',
            'grpc-opts',
            'h2-opts',
            'ws-opts',
            'httpupgrade-opts',
            'tls',
            'sni',
            'servername',
            'server-name',
            'server_name',
            'encryption',
            'skip-cert-verify',
            'alpn',
            'udp',
            'security',
            'fingerprint',
            'public-key',
            'short-id',
          }.contains(key),
        )) {
      throw const VlessOptionError(VlessIssue.options);
    }
    final tls = options['tls'] ?? true;
    if ((options.containsKey('tls') && options['tls'] is! bool) ||
        !const {null, 'tls', 'reality'}.contains(options['security']) ||
        !const {null, '', 'none'}.contains(options['encryption']) ||
        (tls == false &&
            (options['security'] != null ||
                names.isNotEmpty ||
                fingerprint != null ||
                alpn != null ||
                options['skip-cert-verify'] == true ||
                const {'grpc', 'xhttp', 'h2'}.contains(kind)))) {
      throw const VlessOptionError(VlessIssue.security);
    }
    if ((options.containsKey('alpn') &&
            (alpn is! List ||
                alpn.isEmpty ||
                alpn.length > 32 ||
                alpn.any(
                  (value) => value is! String || !_protocol.hasMatch(value),
                ))) ||
        (options.containsKey('skip-cert-verify') &&
            options['skip-cert-verify'] is! bool) ||
        (options.containsKey('udp') && options['udp'] is! bool)) {
      throw const VlessOptionError(VlessIssue.options);
    }
    if (flow is! String ||
        !const {
          '',
          'xtls-rprx-vision',
          'xtls-rprx-vision-udp443',
        }.contains(flow) ||
        (flow.isNotEmpty && (tls != true || kind != 'tcp'))) {
      throw const VlessOptionError(VlessIssue.flow);
    }
    if (!const {
          null,
          '',
          'none',
          'plain',
          'packetaddr',
          'xudp',
        }.contains(encoding) ||
        (options.containsKey('packet-encoding') && encoding == null) ||
        (flow.isNotEmpty && encoding != null && encoding != 'xudp')) {
      throw const VlessOptionError(VlessIssue.encoding);
    }
    if (flow.isEmpty && encoding == null && !reality) return;
    probes?._vless.add((
      flow,
      encoding as String?,
      reality,
      fingerprint as String?,
    ));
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
