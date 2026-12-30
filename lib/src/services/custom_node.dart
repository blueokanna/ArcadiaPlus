import 'dart:convert';
import 'dart:io';

import 'subscription_content.dart';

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
  openvpn('OpenVPN');

  const NodeKind(this.label);
  final String label;
  bool get uuid => this == vless || this == vmess || this == tuic;
  bool get account => this == socks5 || this == http || this == openvpn;
  bool get stream => this == vless || this == vmess || this == trojan;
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

  static String compose(
    NodeKind kind,
    Map<String, String> fields, {
    required bool tls,
    required String network,
    required bool vision,
    required String fingerprint,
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
        name.length > 128 ||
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
    if (kind == NodeKind.tuic || !kind.uuid) {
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
    if (tls &&
        value('sni').isNotEmpty &&
        kind != NodeKind.ss &&
        kind != NodeKind.socks5) {
      node[kind == NodeKind.vmess ? 'servername' : 'sni'] = value('sni');
    }
    if (kind.stream) {
      node['network'] = network;
      if (tls && fingerprint.isNotEmpty) {
        node['client-fingerprint'] = fingerprint;
      }
      if (network == 'ws') {
        node['ws-opts'] = {
          'path': value('path').isEmpty ? '/' : value('path'),
          if (value('host').isNotEmpty) 'headers': {'Host': value('host')},
        };
      } else if (network == 'grpc') {
        node['grpc-opts'] = {'grpc-service-name': value('path')};
      } else if (network != 'tcp') {
        throw invalid;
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
    if (utf8.encode(content).length > 65536) throw invalid;
    return content;
  }
}
