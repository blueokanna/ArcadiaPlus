import 'dart:io';

/// One transport boundary for primary, fallback, domain and bootstrap queries.
/// Encryption does not grant permission to send a private name to a new operator.
abstract final class EncryptedDnsPolicy {
  static const aliDnsHttps = 'https://223.5.5.5/dns-query';
  static const aliDnsTlsIpv6 = 'tls://[2400:3200::1]:853#dns.alidns.com';
  static const quad9Tls = 'tls://9.9.9.9:853#dns.quad9.net';
  static const quad9TlsIpv6 = 'tls://[2620:fe::fe]:853#dns.quad9.net';
  static const adGuardTls = 'tls://94.140.14.14:853#dns.adguard-dns.com';

  // Corduit 0.4.7 requires a nonempty upstream group. Preserve a split DNS
  // match even when none of its servers can be upgraded. Loopback plus a
  // reserved TLS identity prevents sending the query to a public resolver.
  static const closedRoute = 'tls://127.0.0.1:1#blocked.invalid';

  static String _plainAddress(String value) {
    final ip = InternetAddress.tryParse(value);
    if (ip != null) return ip.address;
    final endpoint = Uri.tryParse(
      value.contains('://') ? value : 'udp://$value',
    );
    if (endpoint == null ||
        !const {'udp', 'tcp'}.contains(endpoint.scheme) ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.path.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        (endpoint.hasPort && endpoint.port != 53)) {
      return value;
    }
    return InternetAddress.tryParse(endpoint.host)?.address ?? value;
  }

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
    '1.0.0.1': 'https://1.0.0.1/dns-query',
    '2606:4700:4700::1111': 'https://[2606:4700:4700::1111]/dns-query',
    '2606:4700:4700::1001': 'https://[2606:4700:4700::1001]/dns-query',
    '8.8.8.8': 'https://8.8.8.8/dns-query',
    '8.8.4.4': 'https://8.8.4.4/dns-query',
    '2001:4860:4860::8888': 'https://[2001:4860:4860::8888]/dns-query',
    '2001:4860:4860::8844': 'https://[2001:4860:4860::8844]/dns-query',
    '9.9.9.9': quad9Tls,
    '149.112.112.112': 'tls://149.112.112.112:853#dns.quad9.net',
    '2620:fe::fe': quad9TlsIpv6,
    '2620:fe::9': 'tls://[2620:fe::9]:853#dns.quad9.net',
    '94.140.14.14': adGuardTls,
    '94.140.15.15': 'tls://94.140.15.15:853#dns.adguard-dns.com',
    '2a10:50c0::ad1:ff': 'tls://[2a10:50c0::ad1:ff]:853#dns.adguard-dns.com',
    '2a10:50c0::ad2:ff': 'tls://[2a10:50c0::ad2:ff]:853#dns.adguard-dns.com',
  };

  static bool _dnsName(String name) =>
      name.length <= 253 &&
      !RegExp(r'^[0-9.]+$').hasMatch(name) &&
      name
          .split('.')
          .every(
            (label) =>
                label.isNotEmpty &&
                label.length <= 63 &&
                !label.startsWith('-') &&
                !label.endsWith('-') &&
                RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(label),
          );

  static bool accepts(String value, {bool literal = false}) {
    try {
      if (RegExp(r'[^\x21-\x7e]|\\').hasMatch(value)) return false;
      final uri = Uri.tryParse(value);
      if (uri == null) return false;
      final http = uri.scheme == 'https' || uri.scheme == 'h3';
      if (!uri.hasAuthority ||
          (!http && uri.scheme != 'tls' && uri.scheme != 'quic')) {
        return false;
      }
      // Validate the raw authority/path too. Uri normalizes escapes, empty
      // ports and dot segments before Corduit sees the original string.
      final endpoint = value.substring(uri.scheme.length + 3).split('#').first;
      final slash = endpoint.indexOf('/');
      final authority = slash < 0 ? endpoint : endpoint.substring(0, slash);
      if (authority.contains(RegExp(r'[%@?]|:0*$')) ||
          (slash >= 0 && (!http || endpoint.length - slash > 8192)) ||
          (uri.hasPort && (uri.port <= 0 || uri.port > 65535))) {
        return false;
      }
      final address = InternetAddress.tryParse(uri.host);
      if (address == null && (literal || !_dnsName(uri.host))) return false;
      if (!uri.hasFragment) return true;
      final identity = value.substring(value.indexOf('#') + 1);
      final ip = InternetAddress.tryParse(identity);
      return ip == null
          ? _dnsName(identity)
          : ip == address && !identity.contains('%');
    } on FormatException {
      return false;
    }
  }

  static Map<String, dynamic> apply(
    Map<String, dynamic> config, {
    bool strict = true,
    bool subscription = false,
    bool proxiedPrimary = false,
    bool customUpstreams = false,
    void Function(String)? onWarning,
  }) {
    final unsupported = <String>{};
    final plaintextRoles = <String>{};
    final closed = <String>{};
    List<String> encrypted(Object? raw, String role, {bool literal = false}) {
      final source = (raw as List?)?.cast<String>() ?? const <String>[];
      // Explicit UDP plus the network snapshot forms one ordinary QX group.
      // Never upgrade just one member and keep a plaintext retry path.
      final physical = source.contains('system://physical');
      final accepted = <String>{};
      var keptPlaintext = false;
      for (final entry in source) {
        final value = entry.trim();
        final address = _plainAddress(value);
        final upgraded = physical ? value : dnsUpgrades[address] ?? value;
        if (!accepts(upgraded, literal: literal)) {
          if (!strict) {
            accepted.add(value);
            keptPlaintext = true;
            continue;
          }
          if (subscription &&
              (role == 'nameserver-policy' ||
                  (!customUpstreams &&
                      role == 'default-nameserver' &&
                      const {
                        '114.114.114.114',
                        '114.114.115.115',
                      }.contains(address)))) {
            plaintextRoles.add(role);
            continue;
          }
          // A URI may contain credentials, a token in its path or a query.
          final literalAddress = InternetAddress.tryParse(value);
          unsupported.add(
            literalAddress == null ? role : '$role: ${literalAddress.address}',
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
    final dedicated = {
      for (final key in const ['proxy_server_nameserver', 'direct_nameserver'])
        if (config.containsKey(key))
          key: encrypted(config[key], key.replaceAll('_', '-')),
    };
    final bootstrap = encrypted(
      config['default_nameserver'],
      'default-nameserver',
      literal: true,
    );
    final policy = <String, List<String>>{};
    for (final entry in (config['nameserver_policy'] as Map).entries) {
      final key = entry.key as String;
      if (entry.value case ['rcode://success']) {
        policy[key] = const ['rcode://success'];
        continue;
      }
      // Do not send the name of a private split resolver to an inferred
      // public bootstrap server. An explicit encrypted bootstrap may resolve it.
      final group = encrypted(
        entry.value,
        'nameserver-policy',
        literal: strict && subscription && bootstrap.isEmpty,
      );
      if (strict && subscription && group.isEmpty) {
        closed.add(key);
        plaintextRoles.add('nameserver-policy');
        policy[key] = const [closedRoute];
      } else {
        policy[key] = group;
      }
    }
    if (!strict) {
      if (plaintextRoles.isNotEmpty) {
        onWarning?.call(
          'Subscription DNS may use plaintext for ${plaintextRoles.join(', ')}. '
          'Configure encrypted servers for these roles or enable strict encrypted DNS.',
        );
      }
      return {
        ...config,
        ...dedicated,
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
    if (plaintextRoles.isNotEmpty) {
      onWarning?.call(
        'Strict DNS excluded incompatible subscription endpoints in '
        '${plaintextRoles.join(', ')}. ${closed.length} split DNS routes are blocked.',
      );
    }
    // Never send a bootstrap query directly to a proxied primary server.
    final candidates = proxiedPrimary
        ? dedicated['proxy_server_nameserver'] ?? const <String>[]
        : {...selected, ...fallback};
    final bootstrapServers = bootstrap.isNotEmpty
        ? bootstrap
        : candidates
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
      ...dedicated,
      'enable': true,
      'nameservers': selected,
      'fallback': fallback,
      'default_nameserver': bootstrapServers,
      'nameserver_policy': policy,
      if (closed.isNotEmpty)
        'fake_ip_filter': {
          ...?config['fake_ip_filter'] as List?,
          ...closed,
        }.toList(),
    };
  }
}
