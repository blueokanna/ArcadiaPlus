import 'dart:io';

/// One transport boundary for primary, fallback, domain and bootstrap queries.
/// Encryption does not grant permission to send a private name to a new operator.
abstract final class EncryptedDnsPolicy {
  static const aliDnsHttps = 'https://223.5.5.5/dns-query';
  static const aliDnsTlsIpv6 = 'tls://[2400:3200::1]:853#dns.alidns.com';
  static const quad9Tls = 'tls://9.9.9.9:853#dns.quad9.net';
  static const quad9TlsIpv6 = 'tls://[2620:fe::fe]:853#dns.quad9.net';
  static const adGuardTls = 'tls://94.140.14.14:853#dns.adguard-dns.com';

  static const defaults = [
    aliDnsHttps,
    aliDnsTlsIpv6,
    'https://223.6.6.6/dns-query',
    'tls://[2400:3200:baba::1]:853#dns.alidns.com',
  ];

  // Preserve the operator and its filtering profile when upgrading a literal.
  static const dnsUpgrades = {
    '119.29.29.29': 'tls://1.12.12.12#dot.pub',
    '223.5.5.5': aliDnsHttps,
    '223.6.6.6': 'https://223.6.6.6/dns-query',
    '2400:3200::1': aliDnsTlsIpv6,
    '2400:3200:baba::1': 'tls://[2400:3200:baba::1]:853#dns.alidns.com',
    '1.1.1.1': 'https://1.1.1.1/dns-query',
    '8.8.8.8': 'https://8.8.8.8/dns-query',
    '9.9.9.9': quad9Tls,
    '149.112.112.112': 'tls://149.112.112.112:853#dns.quad9.net',
    '2620:fe::fe': quad9TlsIpv6,
    '2620:fe::9': 'tls://[2620:fe::9]:853#dns.quad9.net',
    '94.140.14.14': adGuardTls,
    '94.140.15.15': 'tls://94.140.15.15:853#dns.adguard-dns.com',
    '2a10:50c0::ad1:ff': 'tls://[2a10:50c0::ad1:ff]:853#dns.adguard-dns.com',
    '2a10:50c0::ad2:ff': 'tls://[2a10:50c0::ad2:ff]:853#dns.adguard-dns.com',
  };

  static bool accepts(String value, {bool literal = false}) {
    try {
      if (RegExp(r':0+(?:[/#?]|$)').hasMatch(value)) return false;
      final uri = Uri.tryParse(value);
      if (uri == null) return false;
      final http = uri.scheme == 'https' || uri.scheme == 'h3';
      final host = uri.host;
      final validHost =
          host.isNotEmpty &&
          host.length <= 253 &&
          !host.startsWith('.') &&
          !host.endsWith('.') &&
          RegExp(r'^[a-zA-Z0-9_.:\-]+$').hasMatch(host);
      return validHost &&
          uri.hasAuthority &&
          const {'https', 'tls', 'quic', 'h3'}.contains(uri.scheme) &&
          uri.userInfo.isEmpty &&
          !uri.authority.contains('%') &&
          (http
              ? (!uri.hasQuery || uri.path.startsWith('/'))
              : (uri.path.isEmpty && !uri.hasQuery)) &&
          (!uri.hasFragment ||
              (uri.fragment.isNotEmpty &&
                  RegExp(r'^[a-zA-Z0-9_.:\-]+$').hasMatch(uri.fragment))) &&
          (!uri.hasPort || (uri.port > 0 && uri.port <= 65535)) &&
          !RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value) &&
          (!literal || InternetAddress.tryParse(uri.host) != null);
    } on FormatException {
      return false;
    }
  }

  static Map<String, dynamic> apply(
    Map<String, dynamic> config, {
    bool strict = true,
    void Function(String)? onWarning,
  }) {
    final unsupported = <String>{};
    final plaintextRoles = <String>{};
    List<String> encrypted(Object? raw, String role, {bool literal = false}) {
      final source = (raw as List?)?.cast<String>() ?? const <String>[];
      final accepted = <String>{};
      var keptPlaintext = false;
      for (final entry in source) {
        final value = entry.trim();
        final upgraded = dnsUpgrades[value] ?? value;
        if (!accepts(upgraded, literal: literal)) {
          if (!strict) {
            accepted.add(value);
            keptPlaintext = true;
            continue;
          }
          final uri = Uri.tryParse(value);
          final label = uri != null && uri.userInfo.isNotEmpty
              ? '${uri.scheme}://${uri.host}'
              : value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
          unsupported.add(
            '$role: ${label.length > 160 ? label.substring(0, 160) : label}',
          );
          continue;
        }
        accepted.add(upgraded);
      }
      if (keptPlaintext) {
        plaintextRoles.add(role);
      }
      return accepted.toList(growable: false);
    }

    final nameservers = encrypted(config['nameservers'], 'nameservers');
    final selected = nameservers.isEmpty ? defaults : nameservers;
    final fallback = encrypted(config['fallback'], 'fallback');
    final bootstrap = encrypted(
      config['default_nameserver'],
      'default-nameserver',
      literal: true,
    );
    final policy = <String, List<String>>{
      for (final entry in (config['nameserver_policy'] as Map).entries)
        entry.key as String: encrypted(entry.value, 'nameserver-policy'),
    };
    if (!strict) {
      if (plaintextRoles.isNotEmpty) {
        onWarning?.call(
          'Subscription DNS may use plaintext for ${plaintextRoles.join(', ')}.',
        );
      }
      return {
        ...config,
        'nameservers': selected,
        'fallback': fallback,
        'default_nameserver': bootstrap,
        'nameserver_policy': policy,
      };
    }
    if (unsupported.isNotEmpty) {
      throw FormatException(
        'Encrypted DNS requires verified DoH/DoT/DoQ on every path. '
        'Incompatible endpoints: ${unsupported.take(12).join('; ')}'
        '${unsupported.length > 12 ? '; …' : ''}. '
        'Keep private DNS rules intact: configure their encrypted endpoints '
        'or turn off encrypted DNS protection to use subscription DNS.',
      );
    }
    final bootstrapServers = bootstrap.isNotEmpty
        ? bootstrap
        : {...selected, ...fallback}
              .where((server) => accepts(server, literal: true))
              .toList(growable: false);
    if (bootstrapServers.isEmpty) {
      throw const FormatException(
        'Encrypted DNS: hostname-only resolvers need an explicit encrypted '
        'IP-literal bootstrap endpoint. System DNS is not used.',
      );
    }
    return {
      ...config,
      'enable': true,
      'nameservers': selected,
      'fallback': fallback,
      'default_nameserver': bootstrapServers,
      'nameserver_policy': policy,
    };
  }
}
