import 'dart:io';

import 'dns_transport_compatibility.dart';
import 'encrypted_dns_policy.dart';

/// How the engine reaches an upstream resolver.
///
/// The badges are protocol names (`DoH`, `DoT`, `DoQ`, `UDP`), which are the
/// same in every locale — translating them would make them harder to recognise,
/// not easier — so they are not part of the string catalogue on purpose.
enum DnsUpstreamKind {
  /// DNS over HTTPS: `https://dns.example/dns-query`.
  doh('DoH'),

  /// DNS over HTTP/3: `h3://dns.example/dns-query`.
  doh3('DoH3'),

  /// DNS over TLS: `tls://1.1.1.1`.
  dot('DoT'),

  /// DNS over QUIC: `quic://dns.example`.
  quic('DoQ'),

  /// Plain UDP/TCP to a literal address (`1.1.1.1`, `1.1.1.1:5353`).
  plain('UDP'),

  /// The platform's own resolver (`system://`).
  system('System'),

  /// A DHCP-advertised resolver (`dhcp://eth0`).
  dhcp('DHCP'),

  /// Neither a known scheme nor an address literal. Still stored and handed to
  /// the engine untouched: the engine is the authority on what it accepts, and
  /// refusing here would turn "this build does not recognise it" into "you may
  /// not use it".
  unknown('?');

  const DnsUpstreamKind(this.badge);

  /// Short label for the editor, e.g. `DoH`.
  final String badge;
}

final _addressWithPort = RegExp(
  r'^(?:\[([^\]]+)\](?:[:@]([0-9]+))?|([^:@]+)[:@]([0-9]+))$',
);

/// Classifies an upstream address the way the engine would read it.
///
/// The scheme decides everything when there is one; without a scheme only an
/// address literal is a usable upstream, because a bare hostname would have to
/// be resolved before it could resolve anything.
DnsUpstreamKind classifyUpstream(String address) {
  final value = address.trim().toLowerCase();
  if (value.isEmpty) return DnsUpstreamKind.unknown;

  final schemeEnd = value.indexOf('://');
  if (schemeEnd > 0) {
    return switch (value.substring(0, schemeEnd)) {
      'https' => DnsUpstreamKind.doh,
      'h3' => DnsUpstreamKind.doh3,
      'tls' => DnsUpstreamKind.dot,
      'quic' => DnsUpstreamKind.quic,
      'system' => DnsUpstreamKind.system,
      'dhcp' => DnsUpstreamKind.dhcp,
      _ => DnsUpstreamKind.unknown,
    };
  }

  return isAddressLiteral(value)
      ? DnsUpstreamKind.plain
      : DnsUpstreamKind.unknown;
}

/// Whether [value] is a bare IPv4/IPv6 literal, with or without a port.
bool isAddressLiteral(String value) => _literalAddress(value) != null;

/// A bootstrap resolver must be reachable without resolving its own host.
bool isBootstrapUpstream(String value) {
  final address = value.trim();
  if (isAddressLiteral(address)) return true;
  if (!EncryptedDnsPolicy.accepts(address, literal: true)) return false;
  try {
    DnsTransportCompatibility.upstream(address);
    return true;
  } on FormatException {
    return false;
  }
}

/// Whether [address] points back at this machine.
///
/// Used to keep the platform's own resolver out of the upstream list: on
/// systems where the OS resolver is the proxy's own DNS listener (systemd's
/// `127.0.0.53` stub, or this app's `dns.listen`), appending it would make the
/// engine query itself.
bool isLoopbackLiteral(String address) =>
    _literalAddress(address)?.isLoopback ?? false;

InternetAddress? _literalAddress(String address) {
  final value = address.trim();
  if (value.contains('%')) return null;
  final literal = InternetAddress.tryParse(value);
  if (literal != null) return literal;

  final match = _addressWithPort.firstMatch(value);
  if (match == null) return null;
  final portText = match[2] ?? match[4];
  if (portText != null) {
    final port = int.tryParse(portText);
    if (port == null || port < 1 || port > 65535) return null;
  }
  return InternetAddress.tryParse((match[1] ?? match[3])!);
}

/// What kind of resolver a preset is, for the badge shown on its chip.
enum DnsPresetTag {
  /// A resolver to reach for first: fast, well-run, widely reachable.
  recommended,

  /// Picked for a no-logging policy.
  privacy,

  /// Blocks malicious domains. Some operators also block ads or trackers.
  protection,

  /// Reachable from mainland China without a proxy in front of it.
  domestic,
}

/// One resolver the editor can add without making the user type it.
class DnsPreset {
  const DnsPreset(this.address, this.label, this.tag);

  /// Exactly what is written into `nameservers` / `fallback`.
  final String address;

  /// Provider, with the service profile or address family when relevant.
  final String label;

  final DnsPresetTag tag;

  /// How the engine will reach this address.
  DnsUpstreamKind get kind => classifyUpstream(address);
}

/// The resolvers offered in the nameserver/fallback editor.
///
/// Every entry is a published endpoint of the operator named next to it. The
/// list is deliberately short: it is a starting point for people who do not
/// already know which resolver they want, not a directory.
const List<DnsPreset> dnsPresets = [
  DnsPreset(
    'https://1.1.1.1/dns-query',
    'Cloudflare',
    DnsPresetTag.recommended,
  ),
  DnsPreset(
    'https://8.8.8.8/dns-query',
    'Google Public DNS',
    DnsPresetTag.recommended,
  ),
  DnsPreset('tls://1.1.1.1', 'Cloudflare', DnsPresetTag.privacy),
  DnsPreset(EncryptedDnsPolicy.quad9Tls, 'Quad9 IPv4', DnsPresetTag.protection),
  DnsPreset(
    EncryptedDnsPolicy.quad9TlsIpv6,
    'Quad9 IPv6',
    DnsPresetTag.protection,
  ),
  DnsPreset(
    EncryptedDnsPolicy.adGuardTls,
    'AdGuard DNS',
    DnsPresetTag.protection,
  ),
  DnsPreset(
    'quic://dns.adguard-dns.com',
    'AdGuard DNS',
    DnsPresetTag.protection,
  ),
  DnsPreset(
    'quic://p1.freedns.controld.com',
    'Control D Malware',
    DnsPresetTag.protection,
  ),
  DnsPreset(
    EncryptedDnsPolicy.aliDnsHttps,
    'AliDNS IPv4',
    DnsPresetTag.domestic,
  ),
  DnsPreset(
    EncryptedDnsPolicy.aliDnsTlsIpv6,
    'AliDNS IPv6',
    DnsPresetTag.domestic,
  ),
  DnsPreset(
    'quic://223.5.5.5:853#dns.alidns.com',
    'AliDNS IPv4',
    DnsPresetTag.domestic,
  ),
  DnsPreset(
    'quic://[2400:3200::1]:853#dns.alidns.com',
    'AliDNS IPv6',
    DnsPresetTag.domestic,
  ),
  DnsPreset('tls://dot.pub', 'DNSPod', DnsPresetTag.domestic),
  DnsPreset('119.29.29.29', 'DNSPod', DnsPresetTag.domestic),
  DnsPreset('223.5.5.5', 'AliDNS IPv4', DnsPresetTag.domestic),
];
