import 'dart:convert';
import 'dart:io' show InternetAddress, Platform;

/// Explicit Corduit listeners extend the profile's standard proxy ports.
abstract final class ProfileListeners {
  static const _types = {
    'http': 'http',
    'socks': 'socks5',
    'socks5': 'socks5',
    'mixed': 'mixed',
    'redir': 'redir',
    'tproxy': 'tproxy',
    'mitm': 'mitm',
    'tls-mitm': 'mitm',
    'tls_mitm': 'mitm',
    'https-mitm': 'mitm',
    'ssl-mitm': 'mitm',
    'trojan': 'trojan',
    'vless': 'vless',
    'gost': 'gost-relay',
    'gost-relay': 'gost-relay',
    'ss': 'shadowsocks',
    'shadowsocks': 'shadowsocks',
    'snell': 'snell',
  };
  static const _plain = {'http', 'socks5', 'mixed', 'mitm'};
  static const _transparent = {'redir', 'tproxy'};
  static final _controls = RegExp(r'[\x00-\x1f\x7f]');

  static bool declared(Map profile) =>
      profile.containsKey('listeners') || profile.containsKey('inbounds');

  static int? standardPort(Object? value, String setting) {
    if (value == null) return null;
    if (value is int && value >= 0 && value <= 65535) {
      return value == 0 ? null : value;
    }
    throw FormatException('Invalid $setting');
  }

  static void append(
    List<Map<String, dynamic>> inbounds,
    Map<String, dynamic> profile, {
    required bool local,
    required bool allowLan,
    required bool authenticated,
  }) {
    if (!declared(profile)) return;
    if (!local) {
      throw const FormatException('Explicit listeners require a local file');
    }
    if (profile.containsKey('listeners') && profile.containsKey('inbounds')) {
      throw const FormatException('Declare listeners only once');
    }
    final entries = profile.containsKey('listeners')
        ? profile['listeners']
        : profile['inbounds'];
    if (entries is! List || entries.length > 256) {
      throw const FormatException('Expected a list of at most 256 listeners');
    }
    final tags = {for (final inbound in inbounds) inbound['tag'] as String};
    for (final (index, entry) in entries.indexed) {
      final position = index + 1;
      if (entry is! Map<String, dynamic>) {
        throw FormatException('Listener $position requires a mapping');
      }
      final options = Map<String, dynamic>.of(entry);
      final type = options.remove('type');
      if (type == 'tun') {
        throw const FormatException('Enable TUN through platform settings');
      }
      final protocol = type is String ? _types[type.toLowerCase()] : null;
      final tag = options.remove('tag');
      final name = options.remove('name');
      final label = tag ?? name;
      if (protocol == null ||
          label is! String ||
          label.isEmpty ||
          label.trim() != label ||
          _controls.hasMatch(label) ||
          (tag != null && name != null) ||
          !tags.add(label)) {
        throw FormatException('Invalid or duplicate listener $position');
      }
      final listen = options.remove('listen') ?? '127.0.0.1';
      final ip = listen is String ? InternetAddress.tryParse(listen) : null;
      final port = standardPort(
        options.remove('port'),
        'listener $position port',
      );
      if (ip == null ||
          port == null ||
          ip.isMulticast ||
          ip.address.contains('%') ||
          ip.address == '255.255.255.255') {
        throw FormatException(
          'Listener $position requires an IP address and port',
        );
      }
      if (!ip.isLoopback &&
          (!allowLan || (_plain.contains(protocol) && !authenticated))) {
        throw FormatException(
          'Listener $position requires Allow LAN and proxy authentication',
        );
      }
      if (_transparent.contains(protocol) &&
          !(Platform.isLinux || Platform.isAndroid)) {
        throw const FormatException(
          'REDIRECT and TPROXY require Linux or Android',
        );
      }
      if (options.containsKey('options') ||
          options.containsKey('inbound_type') ||
          (const {'http', 'socks5', 'mixed'}.contains(protocol) &&
              options.keys.any(
                (field) =>
                    field != 'allowed-hosts' &&
                    !(protocol != 'http' && field == 'tun-mitm'),
              ))) {
        throw FormatException('Unexpected field in listener $position');
      }
      if (inbounds.any((inbound) {
        if (inbound['port'] != port) return false;
        final existing = InternetAddress.tryParse(inbound['listen'] as String);
        return existing == ip ||
            (existing?.type == ip.type &&
                (const {'0.0.0.0', '::'}.contains(existing?.address) ||
                    const {'0.0.0.0', '::'}.contains(ip.address)));
      })) {
        throw FormatException(
          'Listener $position conflicts with another binding',
        );
      }
      inbounds.add({
        'inbound_type': protocol,
        'tag': label,
        'listen': ip.address,
        'port': port,
        'options': jsonEncode(options),
      });
    }
  }
}
