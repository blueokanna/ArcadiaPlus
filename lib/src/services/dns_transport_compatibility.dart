import 'encrypted_dns_policy.dart';

/// Keep the known public aliases usable without a bootstrap lookup. Preserve
/// explicit certificate identities and private endpoints on all transports.
abstract final class DnsTransportCompatibility {
  static const replacements = {
    'https://dns.cloudflare.com/dns-query': 'https://1.1.1.1/dns-query',
    'https://cloudflare-dns.com/dns-query': 'https://1.1.1.1/dns-query',
    'https://dns.google/dns-query': 'https://8.8.8.8/dns-query',
    'https://dns.alidns.com/dns-query': EncryptedDnsPolicy.aliDnsHttps,
    'https://doh.pub/dns-query': 'tls://1.12.12.12#dot.pub',
    'https://dns.quad9.net/dns-query': EncryptedDnsPolicy.quad9Tls,
    'https://dns.adguard-dns.com/dns-query': EncryptedDnsPolicy.adGuardTls,
    'https://freedns.controld.com/p1': 'tls://p1.freedns.controld.com',
  };

  static String upstream(String value, {void Function(String)? onWarning}) {
    final original = value.trim();
    final compatible = replacements[original];
    if (compatible != null) {
      onWarning?.call(
        'DNS compatibility: $original → $compatible (same operator, certificate verification enabled).',
      );
      return compatible;
    }
    if (RegExp(r'^(?:https|h3)://', caseSensitive: false).hasMatch(original) &&
        !EncryptedDnsPolicy.accepts(original)) {
      throw const FormatException(
        'Invalid DoH/DoH3 endpoint. Use a DNS hostname or a matching IP address for certificate verification.',
      );
    }
    return original;
  }

  static Map<String, dynamic> apply(
    Map<String, dynamic> config, {
    void Function(String)? onWarning,
    bool isolateUnsupportedPolicy = false,
  }) {
    List<String> convert(Object? value, {bool policy = false}) {
      final servers = <String>{};
      for (final server in (value as List? ?? const [])) {
        try {
          servers.add(upstream(server as String, onWarning: onWarning));
        } on FormatException {
          if (!policy || !isolateUnsupportedPolicy) rethrow;
          // Preserve the empty group. Strict DNS will close the route.
          onWarning?.call('Skipped an incompatible split DNS transport.');
        }
      }
      return servers.toList(growable: false);
    }

    return {
      ...config,
      for (final key in const ['nameservers', 'fallback', 'default_nameserver'])
        key: convert(config[key]),
      for (final key in const ['proxy_server_nameserver', 'direct_nameserver'])
        if (config.containsKey(key)) key: convert(config[key]),
      'nameserver_policy': {
        for (final entry in (config['nameserver_policy'] as Map).entries)
          entry.key: convert(entry.value, policy: true),
      },
    };
  }
}
