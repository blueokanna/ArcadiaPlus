import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';

import '../utils/bounded_bytes.dart';
import 'subscription_content.dart';

typedef ManualNode = ({String name, String type, String options});
typedef NodeForm = ({
  NodeKind kind,
  Map<String, String> fields,
  bool tls,
  String network,
  bool vision,
  String fingerprint,
  bool skipVerification,
});

/// Only edit the private selector created by the manual import flow. If the
/// user has added routing or other settings, the source editor owns that file.
abstract final class ManualNodes {
  static List<ManualNode> read(String source) {
    const invalid = FormatException('Use the source editor for this profile');
    final document = jsonDecode(source);
    if (document is! Map ||
        document.length != 3 ||
        document['rules'] is! List ||
        document['rules'].length != 1 ||
        document['rules'][0] != 'MATCH,Proxy' ||
        document['proxy-groups'] is! List ||
        document['proxy-groups'].length != 1) {
      throw invalid;
    }
    final group = document['proxy-groups'][0];
    final nodes = document['proxies'];
    if (group is! Map ||
        group.length != 3 ||
        group['name'] != 'Proxy' ||
        group['type'] != 'select' ||
        nodes is! List ||
        nodes.isEmpty ||
        group['proxies'] is! List ||
        group['proxies'].length != nodes.length) {
      throw invalid;
    }
    return [
      for (final (index, node) in nodes.indexed)
        if (node is Map && node['name'] == group['proxies'][index])
          (
            name: node.remove('name') as String,
            type: node['type'] as String,
            options: jsonEncode(node),
          )
        else
          throw invalid,
    ];
  }

  static List<ManualNode> fromInput(String text) =>
      read(SubscriptionContent.prepare(text));

  static String compose(List<ManualNode> rows) => SubscriptionContent.nodeList([
    for (final row in rows)
      <String, dynamic>{...jsonDecode(row.options) as Map, 'name': row.name},
  ]);
}

enum NodeKind {
  vless('VLESS'),
  vmess('VMess'),
  ss('Shadowsocks'),
  trojan('Trojan'),
  hysteria2('Hysteria 2'),
  tuic('TUIC v5'),
  anytls('AnyTLS'),
  socks5('SOCKS5'),
  http('HTTP / HTTPS'),
  openvpn('OpenVPN'),
  wireguard('WireGuard');

  const NodeKind(this.label);
  final String label;
  bool get uuid => this == vless || this == vmess || this == tuic;
  bool get account => this == socks5 || this == http || this == openvpn;
  bool get hasPassword => this == tuic || !uuid && this != wireguard;
  bool get stream => this == vless || this == vmess || this == trojan;
  bool get hasTlsOptions =>
      stream ||
      this == hysteria2 ||
      this == tuic ||
      this == anytls ||
      this == http;
}

/// A node entered by hand gets a private selector and a single closing rule.
/// Never splice local credentials into a provider's replaceable subscription.
abstract final class CustomNode {
  static final _invalid = RegExp(r'[\x00-\x1f\x7f]');
  static final _uuid = RegExp(
    r'^(?:[a-fA-F0-9]{32}|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12})$',
  );
  static const methods = [
    'aes-128-gcm',
    'aes-256-gcm',
    'chacha20-ietf-poly1305',
    '2022-blake3-aes-128-gcm',
    '2022-blake3-aes-256-gcm',
    '2022-blake3-chacha20-poly1305',
  ];

  /// Use the protocol form only if saving it unchanged reproduces every
  /// option. Pasted definitions may have additional fields or aliases.
  static NodeForm? restore(ManualNode row) {
    final kind = NodeKind.values
        .where((kind) => kind.name == row.type)
        .firstOrNull;
    if (kind == null || row.options.length > 65536) return null;
    try {
      final node = jsonDecode(row.options) as Map;
      final network = (node['network'] ?? node['proto'] ?? 'tcp') as String;
      if (!(kind == NodeKind.openvpn
              ? const {'udp', 'tcp'}
              : const {'tcp', 'ws', 'grpc', 'httpupgrade', 'h2', 'xhttp'})
          .contains(network)) {
        return null;
      }
      final options = node['$network-opts'] as Map? ?? const {};
      final host =
          options['host'] ??
          options['headers']?['Host'] ??
          options['authority'];
      final fields = <String, String>{
        'name': row.name,
        for (final field in [
          'server',
          'port',
          'username',
          'password',
          'uuid',
          'up',
          'down',
          'cipher',
        ])
          if (node[field] != null) field: node[field].toString(),
        'sni': node['sni'] ?? node['servername'] ?? '',
        'packetEncoding': node['packet-encoding'] ?? '',
        'alpn': (node['alpn'] as List?)?.join(',') ?? '',
        'publicKey': node['reality-opts']?['public-key'] ?? '',
        if (kind == NodeKind.wireguard) ...{
          for (final key in _wireGuardText)
            if (node[key] != null) key: node[key] as String,
          'mtu': node['mtu']?.toString() ?? '',
          'dns': (node['dns'] as List?)?.join(', ') ?? '',
          'reserved': (node['reserved'] as List?)?.join(', ') ?? '',
        },
        'shortId': node['reality-opts']?['short-id'] ?? '',
        'obfsPassword': node['obfs-password'] ?? '',
        'relay': node['udp-relay-mode'] ?? 'native',
        'xhttpMode': options['mode'] ?? 'auto',
        'path': options['path'] ?? options['grpc-service-name'] ?? '',
        'host': host is List ? host.join(',') : host ?? '',
      };
      final fingerprint = (node['client-fingerprint'] ?? 'chrome') as String;
      if (!const {'chrome', 'ios', 'randomized', 'off'}.contains(fingerprint) ||
          !const {'', 'xudp'}.contains(fields['packetEncoding']) ||
          !const {'native', 'quic'}.contains(fields['relay']) ||
          !const {
            'auto',
            'stream-one',
            'stream-up',
            'packet-up',
          }.contains(fields['xhttpMode'])) {
        return null;
      }
      final tls = (node['tls'] ?? true) as bool;
      final vision = node['flow'] == 'xtls-rprx-vision';
      final skipVerification = node['skip-cert-verify'] == true;
      final saved = compose(
        kind,
        fields,
        tls: tls,
        network: network,
        vision: vision,
        fingerprint: fingerprint,
        skipVerification: skipVerification,
      );
      final roundTrip = ManualNodes.read(saved).single;
      if (roundTrip.name != row.name ||
          !const DeepCollectionEquality().equals(
            node,
            jsonDecode(roundTrip.options),
          )) {
        return null;
      }
      return (
        kind: kind,
        fields: fields,
        tls: tls,
        network: network,
        vision: vision,
        fingerprint: fingerprint,
        skipVerification: skipVerification,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static const _wireGuardText = [
    'private-key',
    'public-key',
    'preshared-key',
    'ip',
    'ipv6',
  ];

  static Map<String, dynamic> _wireGuard(String Function(String) value) {
    const invalid = FormatException('Invalid WireGuard settings');
    if (value('ip').isEmpty && value('ipv6').isEmpty) throw invalid;
    List<String> items(String key) =>
        value(key).split(',').map((s) => s.trim()).toList();
    int number(String text) => int.tryParse(text, radix: 10) ?? (throw invalid);
    return {
      for (final key in _wireGuardText)
        if (value(key).isNotEmpty) key: value(key),
      if (value('mtu').isNotEmpty) 'mtu': number(value('mtu')),
      if (value('reserved').isNotEmpty)
        'reserved': items('reserved').map(number).toList(),
      if (value('dns').isNotEmpty) ...{
        'remote-dns-resolve': true,
        'dns': items('dns'),
      },
    };
  }

  static String compose(
    NodeKind kind,
    Map<String, String> fields, {
    required bool tls,
    required String network,
    required bool vision,
    required String fingerprint,
    bool skipVerification = false,
  }) {
    const invalid = FormatException('Invalid custom node');
    String value(String key) => (fields[key] ?? '').trim();
    final name = value('name');
    var host = value('server');
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
      if (InternetAddress.tryParse(host)?.type != InternetAddressType.IPv6) {
        throw invalid;
      }
    }
    final endpoint =
        InternetAddress.tryParse(host) != null ||
        host
            .split('.')
            .every(
              RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$')
                  .hasMatch,
            );
    final port = int.tryParse(value('port'), radix: 10);
    if (name.isEmpty ||
        name.length > 512 ||
        !endpoint ||
        host.length > 253 ||
        host.contains('%') ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        fields.values.any(_invalid.hasMatch)) {
      throw invalid;
    }
    final node = <String, dynamic>{
      'name': name,
      'type': kind.name,
      'server': host,
      'port': port,
    };
    if (kind.uuid) {
      if (!_uuid.hasMatch(value('uuid'))) throw invalid;
      node['uuid'] = value('uuid');
    }
    if (kind == NodeKind.wireguard) node.addAll(_wireGuard(value));
    if (kind.hasPassword) {
      final password = fields['password'] ?? '';
      final username = value('username');
      if (kind.account) {
        if (username.isEmpty != password.isEmpty ||
            kind == NodeKind.openvpn && username.isEmpty) {
          throw invalid;
        }
        if (username.isNotEmpty) node['username'] = username;
      } else if (password.isEmpty) {
        throw invalid;
      }
      if (password.isNotEmpty) node['password'] = password;
    }
    if (kind == NodeKind.ss) {
      if (!methods.contains(fields['cipher'])) throw invalid;
      node['cipher'] = fields['cipher'];
    }
    if (kind == NodeKind.vmess) node.addAll({'alterId': 0, 'cipher': 'auto'});
    if (kind.stream || kind == NodeKind.http) node['tls'] = tls;
    if (kind == NodeKind.trojan && !tls) throw invalid;
    if (kind == NodeKind.openvpn) {
      if (!const {'tcp', 'udp'}.contains(network)) throw invalid;
      node['proto'] = network;
    }
    if (skipVerification) {
      if (!kind.hasTlsOptions || !tls || value('publicKey').isNotEmpty) {
        throw invalid;
      }
      node['skip-cert-verify'] = true;
    }
    if (tls &&
        kind.hasTlsOptions &&
        kind != NodeKind.http &&
        value('alpn').isNotEmpty) {
      final protocols = value('alpn').split(',').map((s) => s.trim()).toList();
      if (protocols.length > 32 ||
          protocols.any((s) => !RegExp(r'^[\x21-\x7e]{1,255}$').hasMatch(s))) {
        throw invalid;
      }
      node['alpn'] = protocols;
    }
    if (kind == NodeKind.hysteria2) {
      for (final key in ['up', 'down']) {
        if (value(key).isEmpty) continue;
        final rate = int.tryParse(value(key), radix: 10);
        if (rate == null || rate < 0 || rate > 0xffffffff) throw invalid;
        node[key] = rate;
      }
      final secret = fields['obfsPassword'] ?? '';
      if (secret.isNotEmpty) {
        node['obfs'] = 'salamander';
        node['obfs-password'] = secret;
      }
    }
    if (kind == NodeKind.tuic && value('relay').isNotEmpty) {
      node['udp-relay-mode'] = value('relay');
    }
    if (tls &&
        value('sni').isNotEmpty &&
        (kind.hasTlsOptions || kind == NodeKind.openvpn)) {
      node[kind == NodeKind.vmess ? 'servername' : 'sni'] = value('sni');
    }
    if (kind.stream) {
      node['network'] = network;
      if (tls && fingerprint.isNotEmpty) {
        node['client-fingerprint'] = fingerprint;
      }
      if (network != 'tcp') {
        if (!tls && const {'grpc', 'xhttp', 'h2'}.contains(network)) {
          throw invalid;
        }
        node.addAll(
          SubscriptionContent.streamTransport(
            network,
            value('path'),
            value('host'),
            mode: network == 'xhttp' && value('xhttpMode').isNotEmpty
                ? value('xhttpMode')
                : null,
          ),
        );
      }
      if (kind == NodeKind.vless && value('packetEncoding').isNotEmpty) {
        node['packet-encoding'] = value('packetEncoding');
      }
      if (vision) {
        if (!tls || kind != NodeKind.vless || network != 'tcp') throw invalid;
        node['flow'] = 'xtls-rprx-vision';
      }
      if (kind == NodeKind.vless &&
          (value('publicKey').isNotEmpty || value('shortId').isNotEmpty)) {
        if (!tls || value('sni').isEmpty || value('publicKey').isEmpty) {
          throw invalid;
        }
        node['reality-opts'] = {
          'public-key': value('publicKey'),
          'short-id': value('shortId'),
        };
      }
    }
    final content = SubscriptionContent.nodeList([node]);
    if (content.length > 65536 || utf8Length(content) > 65536) throw invalid;
    return content;
  }
}
