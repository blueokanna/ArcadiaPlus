import 'dart:convert';

import 'config_converter.dart';
import 'profile_download.dart';
import 'subscription_transports.dart';
import 'transport_import.dart';

final class SubscriptionWebPage extends FormatException {
  const SubscriptionWebPage() : super('The subscription returned a web page');
}

/// Convert share links into a self-contained Clash profile before storing them.
/// An unsupported link rejects the whole replacement. Never route around it.
abstract final class SubscriptionContent {
  static final _link = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');
  static final _http = RegExp(r'^https?://', caseSensitive: false);
  static final _invalid = RegExp(r'[\x00-\x1f\x7f]');
  static final _badHost = RegExp(r'[\s/@?#\\]');

  static bool isNode(String text) =>
      _link.hasMatch(text) && !_http.hasMatch(text);

  static ({String content, String? routeCheck, String? transportCheck})
  prepareForImport(String content, {bool allowLocalListeners = false}) {
    String? routes;
    String? transports;
    final prepared = prepare(
      content,
      allowLocalListeners: allowLocalListeners,
      onRouteCheck: (value) => routes = value,
      onTransportCheck: (value) => transports = value,
    );
    return (content: prepared, routeCheck: routes, transportCheck: transports);
  }

  static String prepare(
    String content, {
    bool allowLocalListeners = false,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
  }) {
    if (content.length > ProfileDownload.maxBytes ||
        _utf8Length(content) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    var text = content.trim();
    if (!text.contains(':') && !text.startsWith('{') && !text.startsWith('<')) {
      text = _decode(text).trim();
      content = text;
    }
    if (text.startsWith('<')) throw const SubscriptionWebPage();
    if (text.isEmpty) {
      throw const FormatException('Expected subscription content');
    }
    final first = LineSplitter.split(text)
        .map((s) => s.trim())
        .firstWhere(
          (s) => s.isNotEmpty && !s.startsWith('#'),
          orElse: () => '',
        );
    if (isNode(first)) {
      final generated = _links(text);
      // Only JSON written by _links can take this path. External documents
      // still use the YAML parser's duplicate-key and alias checks.
      ConfigConverter.validateSubscriptionDocument(
        jsonDecode(generated) as Map<String, dynamic>,
        requireEveryNode: true,
        onRouteCheck: onRouteCheck,
        onTransportCheck: onTransportCheck,
      );
      return generated;
    }
    ConfigConverter.validateSubscription(
      content,
      allowLocalListeners: allowLocalListeners,
      onRouteCheck: onRouteCheck,
      onTransportCheck: onTransportCheck,
    );
    return content;
  }

  static String _decode(String input) => utf8.decode(
    base64.decode(base64.normalize(input.replaceAll(RegExp(r'\s+'), ''))),
  );

  static int _utf8Length(String text) {
    var size = 0;
    for (final rune in text.runes) {
      size += switch (rune) {
        <= 0x7f => 1,
        <= 0x7ff => 2,
        <= 0xffff => 3,
        _ => 4,
      };
    }
    return size;
  }

  static String _links(String input) {
    const prefix = '{"proxies":[';
    const group =
        '],"proxy-groups":[{"name":"Proxy","type":"select","proxies":[';
    const suffix = ']}],"rules":["MATCH,Proxy"]}';
    final output = StringBuffer(prefix);
    final members = <String>[];
    final names = <String>{'DIRECT', 'REJECT', 'GLOBAL', 'Proxy'};
    var outputBytes = prefix.length + group.length + suffix.length;
    for (final line in LineSplitter.split(input)) {
      final link = line.trim();
      if (link.isEmpty || link.startsWith('#')) continue;
      if (members.length >= 10000 || link.length > 65536 || !isNode(link)) {
        throw const FormatException('Invalid node list');
      }
      if (_invalid.hasMatch(link)) throw const FormatException('Invalid link');
      final Map<String, dynamic> node;
      try {
        node = _parse(link);
        _validate(node);
      } on TypeError {
        throw const FormatException('Invalid node option type');
      } on FormatException {
        // A URI or JSON parser can include the complete credential in its error.
        if (link.substring(0, link.indexOf(':')).toLowerCase() == 'vless') {
          throw InvalidVlessNode(members.length + 1);
        }
        throw const FormatException('Invalid or unsupported node');
      }
      final server = node['server'];
      final port = int.tryParse('${node['port']}');
      if (server is! String ||
          server.isEmpty ||
          server.length > 253 ||
          _badHost.hasMatch(server) ||
          _invalid.hasMatch(server) ||
          port == null ||
          port < 1 ||
          port > 65535) {
        if (node['type'] == 'vless') throw InvalidVlessNode(members.length + 1);
        throw const FormatException('Invalid node endpoint');
      }
      node['port'] = port;
      final label = (node['name'] as String?)?.trim() ?? '';
      final number = members.length + 1;
      var name = label.isEmpty ? '${node['type']} $number' : label;
      if (_invalid.hasMatch(name) || name.length > 512) {
        throw const FormatException('Invalid node name');
      }
      while (!names.add(name)) {
        name = '$name ($number)';
        if (name.length > 512) {
          throw const FormatException('Duplicate node name');
        }
      }
      node['name'] = name;
      final encoded = jsonEncode(node);
      final member = jsonEncode(name);
      outputBytes +=
          _utf8Length(encoded) +
          _utf8Length(member) +
          (members.isEmpty ? 0 : 2);
      if (outputBytes > ProfileDownload.maxBytes) {
        throw const SubscriptionTooLarge();
      }
      if (members.isNotEmpty) output.write(',');
      output.write(encoded);
      members.add(member);
    }
    if (members.isEmpty) throw const FormatException('Empty node list');
    output.write(group);
    output.writeAll(members, ',');
    output.write(suffix);
    return output.toString();
  }

  static void _validate(Map<String, dynamic> node) {
    if (node.containsKey('uuid') &&
        !SubscriptionTransports.uuid.hasMatch(node['uuid'] as String)) {
      throw const FormatException('Invalid UUID');
    }
    if (node['type'] == 'vmess' &&
        !const {
          'auto',
          'aes-128-gcm',
          'aes128gcm',
          'chacha20-poly1305',
          'chacha20poly1305',
          'none',
          'zero',
        }.contains((node['cipher'] as String).toLowerCase())) {
      throw const FormatException('Invalid VMess cipher');
    }
    for (final key in ['sni', 'servername']) {
      if (node.containsKey(key) && _badHost.hasMatch(_required(node[key]))) {
        throw const FormatException('Invalid TLS server name');
      }
    }
    if (node['type'] == 'socks5' && node.containsKey('username')) {
      for (final key in ['username', 'password']) {
        if (utf8.encode(_required(node[key])).length > 255) {
          throw const FormatException('SOCKS5 credentials too long');
        }
      }
    }
    if (node.containsKey('fingerprint') &&
        !const {
          'off',
          'none',
          'chrome',
          'chromium',
          'randomized',
          'random',
        }.contains(node['fingerprint'])) {
      throw const FormatException('Unsupported fingerprint');
    }
    if (node['alpn'] case List<String> protocols) {
      final required = switch (node['network']) {
        'ws' => 'http/1.1',
        'grpc' => 'h2',
        _ => null,
      };
      if (protocols.any((s) => !RegExp(r'^[\x21-\x7e]{1,255}$').hasMatch(s)) ||
          (required != null &&
              (protocols.length != 1 || protocols.single != required))) {
        throw const FormatException('Invalid ALPN');
      }
    }
    if (node['network'] == 'grpc') {
      final service = node['grpc-opts']['grpc-service-name'] as String;
      if (node['tls'] != true ||
          !RegExp(r'^[a-zA-Z0-9_~./-]{1,1024}$').hasMatch(service) ||
          service.split('/').any((p) => p == '.' || p == '..')) {
        throw const FormatException('Invalid gRPC parameters');
      }
    }
    if (node['network'] == 'ws') {
      final path = node['ws-opts']['path'] as String;
      final host = node['ws-opts']['headers']?['Host'] as String?;
      if (!path.startsWith('/') ||
          _invalid.hasMatch(path) ||
          path.contains(' ') ||
          (host != null &&
              (_badHost.hasMatch(host) || _invalid.hasMatch(host)))) {
        throw const FormatException('Invalid WebSocket parameters');
      }
    }
  }

  static Map<String, String> _vlessQuery(Uri uri) {
    const aliases = {
      'publicKey': 'pbk',
      'public-key': 'pbk',
      'shortId': 'sid',
      'short-id': 'sid',
      'spiderX': 'spx',
      'spider-x': 'spx',
      'serverName': 'sni',
      'server-name': 'sni',
      'servername': 'sni',
      'fingerprint': 'fp',
      'client-fingerprint': 'fp',
      'packet-encoding': 'packetEncoding',
      'allowInsecure': 'insecure',
    };
    final query = <String, String>{};
    // URI components, not form fields. A literal + in a Base64 key is data.
    for (final field in uri.query.split('&')) {
      if (field.isEmpty) continue;
      final split = field.indexOf('=');
      if (split <= 0) throw const FormatException('Invalid VLESS parameter');
      final raw = Uri.decodeComponent(field.substring(0, split));
      final key = aliases[raw] ?? raw;
      var value = Uri.decodeComponent(field.substring(split + 1));
      if (query.containsKey(key) || _invalid.hasMatch(value)) {
        throw const FormatException('Invalid or duplicate VLESS parameter');
      }
      if (const {
        'type',
        'flow',
        'security',
        'fp',
        'packetEncoding',
      }.contains(key)) {
        value = value.toLowerCase();
      }
      query[key] = value;
    }
    if (query['type'] == 'raw') query['type'] = 'tcp';
    if (const {null, '', 'tcp'}.contains(query['type']) &&
        query['path'] == '/') {
      query.remove('path');
    }
    for (final key in [
      'host',
      'path',
      'headerType',
      'encryption',
      'fp',
      'alpn',
      'pqv',
    ]) {
      if (query[key] == '') query.remove(key);
    }
    if (!const {null, '0', 'false'}.contains(query.remove('insecure'))) {
      throw const FormatException('Server verification is required');
    }
    return query;
  }

  static Map<String, dynamic> _parse(String link) {
    final scheme = link.substring(0, link.indexOf(':')).toLowerCase();
    final raw = link.substring(link.indexOf('://') + 3);
    if (scheme == 'sudoku') return TransportImport.sudoku(raw);
    if (scheme == 'naive+https' || scheme == 'naive+quic') {
      return TransportImport.naive(raw, scheme == 'naive+quic');
    }
    if (scheme == 'vmess') {
      final vm = jsonDecode(_decode(raw.split('#').first)) as Map;
      if (!const [null, '', 'none', 'tls'].contains(vm['tls']) ||
          !const [null, '', 'none'].contains(vm['type']) ||
          !const [null, '', 0, '0'].contains(vm['aid'])) {
        throw const FormatException(
          'Unsupported VMess transport or authentication',
        );
      }
      return {
        'name': vm['ps'],
        'type': scheme,
        'server': vm['add'],
        'port': vm['port'],
        'uuid': _required(vm['id']),
        'alterId': 0,
        'cipher': vm['scy'] == null || vm['scy'] == '' ? 'auto' : vm['scy'],
        'tls': vm['tls'] == 'tls',
        if (vm['sni'] != null && vm['sni'] != '') 'servername': vm['sni'],
        if (vm['fp'] != null && vm['fp'] != '') 'fingerprint': vm['fp'],
        if (vm['alpn'] != null && vm['alpn'] != '')
          'alpn': (vm['alpn'] as String).split(','),
        ..._transport(vm['net'] ?? 'tcp', vm['path'], vm['host']),
      };
    }
    if (scheme == 'ss' && !raw.split('#').first.contains('@')) {
      final split = raw.indexOf('#');
      final decoded = _decode(raw.split('#').first);
      final at = decoded.lastIndexOf('@');
      if (at < 1) throw const FormatException('Invalid Shadowsocks link');
      final auth = base64Url.encode(utf8.encode(decoded.substring(0, at)));
      link =
          'ss://$auth${decoded.substring(at)}${split < 0 ? '' : raw.substring(split)}';
    }
    final uri = Uri.parse(link);
    final q = scheme == 'vless' ? _vlessQuery(uri) : uri.queryParameters;
    if ((scheme != 'vless' &&
            uri.queryParametersAll.values.any(
              (values) => values.length != 1,
            )) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        q.keys.any(
          (key) => !switch (scheme) {
            'vless' || 'trojan' => {
              'type',
              'security',
              'sni',
              'alpn',
              'encryption',
              'path',
              'host',
              'serviceName',
              'fp',
              'pbk',
              'sid',
              'flow',
              if (scheme == 'vless') 'packetEncoding',
              if (scheme == 'vless') 'spx',
              'headerType',
            },
            'hy2' ||
            'hysteria2' => {'sni', 'obfs', 'obfs-password', 'insecure'},
            _ => <String>{},
          }.contains(key),
        )) {
      throw const FormatException('Unsupported share link options');
    }
    final user = Uri.decodeComponent(uri.userInfo);
    final node = <String, dynamic>{
      'name': Uri.decodeComponent(uri.fragment),
      'type': scheme,
      'server': uri.host,
      'port': uri.port,
    };
    switch (scheme) {
      case 'ss':
        final auth = user.contains(':') ? user : _decode(user);
        final colon = auth.indexOf(':');
        if (colon < 1) {
          throw const FormatException('Invalid Shadowsocks credentials');
        }
        node['cipher'] = auth.substring(0, colon);
        node['password'] = _required(auth.substring(colon + 1));
      case 'socks5':
        if (user.isNotEmpty) {
          final colon = uri.userInfo.indexOf(':');
          if (colon < 1) {
            throw const FormatException('Invalid SOCKS5 credentials');
          }
          node['username'] = Uri.decodeComponent(
            uri.userInfo.substring(0, colon),
          );
          node['password'] = _required(
            Uri.decodeComponent(uri.userInfo.substring(colon + 1)),
          );
        }
      case 'trojan':
      case 'vless':
        final security = q['security'] ?? (scheme == 'trojan' ? 'tls' : 'none');
        if (!{'tls', 'reality'}.contains(security) ||
            (q.containsKey('serviceName') &&
                (q['type'] != 'grpc' || q.containsKey('path'))) ||
            (q.containsKey('path') && !{'ws', 'grpc'}.contains(q['type'])) ||
            (q.containsKey('host') && !{'ws', 'grpc'}.contains(q['type'])) ||
            ((q['flow'] ?? '').isNotEmpty && scheme != 'vless') ||
            (q['headerType'] ?? 'none') != 'none' ||
            (q['encryption'] ?? 'none') != 'none' ||
            (security != 'reality' &&
                (q.containsKey('pbk') ||
                    q.containsKey('sid') ||
                    q.containsKey('spx')))) {
          throw const FormatException('Unsupported transport security');
        }
        node[scheme == 'vless' ? 'uuid' : 'password'] = _required(user);
        node['tls'] = true;
        if ((q['flow'] ?? '').isNotEmpty) node['flow'] = q['flow'];
        if (q['packetEncoding'] case final String encoding) {
          node['packet-encoding'] = encoding;
        }
        if (security == 'reality') {
          node['security'] = security;
          node['public-key'] = _required(q['pbk']);
          node['short-id'] = q['sid'] ?? '';
          if (q.containsKey('spx')) node['spider-x'] = q['spx'];
        }
        if (q.containsKey('fp')) node['fingerprint'] = q['fp'];
        if (q.containsKey('alpn')) {
          node['alpn'] = q['alpn']!.split(',').map((s) => s.trim()).toList();
        }
        node.addAll(
          _transport(
            q['type'] ?? 'tcp',
            q['serviceName'] ?? q['path'],
            q['host'],
          ),
        );
      case 'hy2':
      case 'hysteria2':
        if (!{'0', 'false'}.contains(q['insecure'] ?? '0')) {
          throw const FormatException('Server verification is required');
        }
        node['type'] = 'hysteria2';
        node['password'] = _required(user);
        for (final key in ['obfs', 'obfs-password']) {
          if (q.containsKey(key)) node[key] = q[key];
        }
      default:
        throw const FormatException('Unsupported node scheme');
    }
    if (q.containsKey('sni')) node['sni'] = q['sni'];
    return node;
  }

  static String _required(Object? value) {
    if (value is String && value.isNotEmpty && !_invalid.hasMatch(value)) {
      return value;
    }
    throw const FormatException('Missing or invalid node option');
  }

  static Map<String, dynamic> _transport(
    String network,
    String? path,
    String? host,
  ) => switch (network) {
    '' || 'tcp' => {},
    'ws' => {
      'network': network,
      'ws-opts': {
        'path': path == null || path.isEmpty ? '/' : path,
        if (host != null && host.isNotEmpty) 'headers': {'Host': host},
      },
    },
    'grpc' => {
      'network': network,
      'grpc-opts': {
        'grpc-service-name': _required(path),
        if (host != null && host.isNotEmpty) 'authority': _required(host),
      },
    },
    _ => throw const FormatException('Unsupported node transport'),
  };
}
