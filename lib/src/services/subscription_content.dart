import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'config_converter.dart';
import 'openvpn_import.dart';
import 'profile_download.dart';
import 'profile_yaml.dart';
import 'subscription_transports.dart';
import 'transport_import.dart';

final class SubscriptionWebPage extends FormatException {
  const SubscriptionWebPage() : super('The subscription returned a web page');
}

typedef PartialImport = ({int kept, int skipped, InvalidVlessNode first});
typedef PreparedSubscription = ({
  String content,
  String? routeCheck,
  String? transportCheck,
  String? vpnCheck,
});

/// Convert share links into a self-contained Clash profile before storing them.
/// Refreshes are atomic. Only a new import can offer a reviewed partial copy.
abstract final class SubscriptionContent {
  static final _link = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');
  static final _http = RegExp(r'^https?://', caseSensitive: false);
  static final _invalid = RegExp(r'[\x00-\x1f\x7f]');
  static final _badHost = RegExp(r'[\s/@?#\\]');

  static bool isNode(String text) =>
      _link.hasMatch(text) && !_http.hasMatch(text);

  static String withOpenVpnLogin((String, (String, String)) input) {
    final (source, (username, password)) = input;
    final decoded = _unpack(source).trim();
    if (!OpenVpnImport.matches(decoded)) {
      throw const FormatException('Expected an OpenVPN client profile');
    }
    return OpenVpnImport.convert(
      decoded,
      username: username,
      password: password,
    );
  }

  static (PreparedSubscription, PartialImport?) prepareCandidate(
    (String, bool, bool) input,
  ) {
    final (content, local, review) = input;
    try {
      return (prepareForImport(content, allowLocalListeners: local), null);
    } on InvalidVlessNode catch (first) {
      if (!review) rethrow;
      // Only retry a bounded document already checked by prepare(). Never
      // redownload the subscription while the user is reviewing the change.
      try {
        final text = _unpack(content).trim();
        var skipped = 0;
        final PreparedSubscription prepared;
        final int kept;
        if (_isLinkList(text)) {
          String? routes;
          String? transports;
          final (generated, count) = _links(
            text,
            onInvalidVless: () => skipped++,
            onRouteCheck: (value) => routes = value,
            onTransportCheck: (value) => transports = value,
          );
          kept = count;
          prepared = (
            content: generated,
            routeCheck: routes,
            transportCheck: transports,
            vpnCheck: null,
          );
        } else {
          final document =
              profileYamlValue(loadYaml(text)) as Map<String, dynamic>;
          skipped = ConfigConverter.removeInvalidVless(
            document,
            allowLocalListeners: local,
          );
          kept = (document['proxies'] as List).length;
          prepared = prepareForImport(
            jsonEncode(document),
            allowLocalListeners: local,
          );
        }
        if (skipped == 0) rethrow;
        return (prepared, (kept: kept, skipped: skipped, first: first));
      } on FormatException {
        throw first;
      } on TypeError {
        throw first;
      }
    }
  }

  static PreparedSubscription prepareForImport(
    String content, {
    bool allowLocalListeners = false,
  }) {
    String? routes;
    String? transports;
    String? vpn;
    final prepared = prepare(
      content,
      allowLocalListeners: allowLocalListeners,
      onRouteCheck: (value) => routes = value,
      onTransportCheck: (value) => transports = value,
      onVpnCheck: (value) => vpn = value,
    );
    return (
      content: prepared,
      routeCheck: routes,
      transportCheck: transports,
      vpnCheck: vpn,
    );
  }

  static String prepare(
    String content, {
    bool allowLocalListeners = false,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
    void Function(String)? onVpnCheck,
  }) {
    if (content.length > ProfileDownload.maxBytes ||
        _utf8Length(content) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    content = _unpack(content);
    final text = content.trim();
    if (OpenVpnImport.matches(text)) {
      content = OpenVpnImport.convert(text);
    } else if (text.startsWith('[') ||
        text.startsWith('- ') && text.contains('type:')) {
      content = nodeList(profileYamlValue(loadYaml(text)));
    } else if (text.startsWith('<')) {
      throw const SubscriptionWebPage();
    }
    if (text.isEmpty) {
      throw const FormatException('Expected subscription content');
    }
    if (_isLinkList(text)) {
      return _links(
        text,
        onRouteCheck: onRouteCheck,
        onTransportCheck: onTransportCheck,
      ).$1;
    }
    ConfigConverter.validateSubscription(
      content,
      allowLocalListeners: allowLocalListeners,
      onRouteCheck: onRouteCheck,
      onTransportCheck: onTransportCheck,
      onVpnCheck: onVpnCheck,
    );
    return content;
  }

  static String _unpack(String content) {
    final text = content.trim();
    return !text.contains(':') &&
            !text.startsWith('{') &&
            !text.startsWith('[') &&
            !text.startsWith('<') &&
            !OpenVpnImport.matches(text)
        ? _decode(text).trim()
        : content;
  }

  /// Accept a single Clash node or a list of nodes from the manual editor.
  /// Keep group names local and preserve the order of the supplied endpoints.
  static String customNodes(String text, String label) {
    final source = text.trim();
    if (source.isEmpty ||
        source.length > ProfileDownload.maxBytes ||
        _utf8Length(source) > ProfileDownload.maxBytes) {
      throw const FormatException('Invalid custom node document');
    }
    if (_isLinkList(source) ||
        OpenVpnImport.matches(source) ||
        !source.contains(':') && !source.startsWith('{')) {
      return source;
    }
    final value = profileYamlValue(loadYaml(source));
    if (value is Map<String, dynamic> && value.containsKey('proxies')) {
      if (value.length != 1) {
        throw const FormatException('Expected nodes without routing');
      }
      return nodeList(value['proxies']);
    }
    if (value is List) return nodeList(value);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected a proxy');
    }
    value.putIfAbsent('name', () => label);
    return nodeList([value]);
  }

  static String nodeList(Object? input) {
    if (input is! List || input.isEmpty || input.length > 10000) {
      throw const FormatException('Expected a list of nodes');
    }
    final names = <String>{'DIRECT', 'REJECT', 'GLOBAL', 'Proxy'};
    final nodes = <Map<String, dynamic>>[];
    for (final (index, raw) in input.indexed) {
      if (raw is! Map<String, dynamic> || raw['type'] is! String) {
        throw const FormatException('Invalid node');
      }
      final label = raw['name'] ?? '${raw['type']} ${index + 1}';
      if (label is! String ||
          label.trim().isEmpty ||
          label.length > 512 ||
          _invalid.hasMatch(label)) {
        throw const FormatException('Invalid node name');
      }
      var name = label.trim();
      while (!names.add(name)) {
        name = '$name (${index + 1})';
        if (name.length > 512) {
          throw const FormatException('Duplicate node label');
        }
      }
      raw['name'] = name;
      nodes.add(raw);
    }
    final doc = <String, dynamic>{
      'proxies': nodes,
      'proxy-groups': [
        {
          'name': 'Proxy',
          'type': 'select',
          'proxies': [for (final node in nodes) node['name']],
        },
      ],
      'rules': ['MATCH,Proxy'],
    };
    ConfigConverter.validateSubscriptionDocument(doc, requireEveryNode: true);
    final result = jsonEncode(doc);
    if (_utf8Length(result) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    return result;
  }

  static bool _isLinkList(String text) => isNode(
    LineSplitter.split(text)
        .map((s) => s.trim())
        .firstWhere(
          (s) => s.isNotEmpty && !s.startsWith('#'),
          orElse: () => '',
        ),
  );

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

  static (String, int) _links(
    String input, {
    void Function()? onInvalidVless,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
  }) {
    const prefix = '{"proxies":[';
    const group =
        '],"proxy-groups":[{"name":"Proxy","type":"select","proxies":[';
    const suffix = ']}],"rules":["MATCH,Proxy"]}';
    final output = StringBuffer(prefix);
    final members = <String>[];
    final names = <String>{'DIRECT', 'REJECT', 'GLOBAL', 'Proxy'};
    var outputBytes = prefix.length + group.length + suffix.length;
    var number = 0;
    for (final line in LineSplitter.split(input)) {
      final link = line.trim();
      if (link.isEmpty || link.startsWith('#')) continue;
      if (++number > 10000 || link.length > 65536 || !isNode(link)) {
        throw const FormatException('Invalid node list');
      }
      if (_invalid.hasMatch(link)) throw const FormatException('Invalid link');
      final Map<String, dynamic> node;
      try {
        node = _parse(link);
        _validate(node);
      } on TypeError {
        throw const FormatException('Invalid node option type');
      } on FormatException catch (error) {
        // A URI or JSON parser can include the complete credential in its error.
        if (link.substring(0, link.indexOf(':')).toLowerCase() == 'vless') {
          if (onInvalidVless == null) {
            throw InvalidVlessNode.from(number, error);
          }
          onInvalidVless();
          continue;
        }
        throw const FormatException('Invalid or unsupported node');
      }
      final label = (node['name'] as String?)?.trim() ?? '';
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
    final generated = output.toString();
    // Only JSON written here takes this path. External documents still use
    // the YAML parser's duplicate-key and alias checks.
    ConfigConverter.validateSubscriptionDocument(
      jsonDecode(generated) as Map<String, dynamic>,
      requireEveryNode: true,
      onRouteCheck: onRouteCheck,
      onTransportCheck: onTransportCheck,
    );
    return (generated, members.length);
  }

  static void _validate(Map<String, dynamic> node) {
    final server = node['server'];
    if (node['type'] == 'vless') {
      SubscriptionTransports.validateVlessEndpoint(server, node['port']);
      // Complete the link's checks before reading the next URI, so that the
      // first rejected node always has its original position in the list.
      if (node['security'] == 'reality') {
        SubscriptionTransports.normalizeReality(node);
      }
      SubscriptionTransports.validateVless(node);
    } else {
      final port = int.tryParse('${node['port']}');
      if (server is! String ||
          server.isEmpty ||
          server.length > 253 ||
          _badHost.hasMatch(server) ||
          _invalid.hasMatch(server) ||
          port == null ||
          port < 1 ||
          port > 65535) {
        throw const FormatException('Invalid node endpoint');
      }
      node['port'] = port;
      if (node.containsKey('uuid') &&
          !SubscriptionTransports.uuid.hasMatch(node['uuid'] as String)) {
        throw const FormatException('Invalid UUID');
      }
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
        throw const VlessOptionError(VlessIssue.serverName);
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
          'ios',
          'randomized',
          'random',
        }.contains(node['fingerprint'])) {
      throw const VlessOptionError(VlessIssue.fingerprint);
    }
    SubscriptionTransports.normalizeStream(node);
    if (node['alpn'] case List<String> protocols) {
      if (protocols.length > 32 ||
          protocols.any((s) => !RegExp(r'^[\x21-\x7e]{1,255}$').hasMatch(s))) {
        throw const VlessOptionError(VlessIssue.transport);
      }
    }
    if (node['network'] == 'grpc') {
      final service = node['grpc-opts']['grpc-service-name'] as String;
      if (node['tls'] != true ||
          !RegExp(r'^[a-zA-Z0-9_~./-]{0,1024}$').hasMatch(service) ||
          (service.startsWith('/') &&
              (service.split('/').length < 3 ||
                  service.endsWith('/') ||
                  service.contains('//'))) ||
          service.split('/').any((p) => p == '.' || p == '..')) {
        throw const VlessOptionError(VlessIssue.transport);
      }
    }
  }

  static Map<String, String> _nodeQuery(Uri uri) {
    const aliases = {
      'publicKey': 'pbk',
      'public-key': 'pbk',
      'public_key': 'pbk',
      'shortId': 'sid',
      'short-id': 'sid',
      'short_id': 'sid',
      'spiderX': 'spx',
      'spider-x': 'spx',
      'spider_x': 'spx',
      'serverName': 'servername',
      'server-name': 'servername',
      'server_name': 'servername',
      'fingerprint': 'fp',
      'client-fingerprint': 'fp',
      'packet-encoding': 'packetEncoding',
      'packet_encoding': 'packetEncoding',
      'allowInsecure': 'insecure',
      'allow_insecure': 'insecure',
      'congestion_control': 'congestion-controller',
      'congestion_controller': 'congestion-controller',
      'udp_relay_mode': 'udp-relay-mode',
    };
    final query = <String, String>{};
    // URI components, not form fields. A literal + in a Base64 key is data.
    for (final field in uri.query.split('&')) {
      if (field.isEmpty) continue;
      final split = field.indexOf('=');
      if (split <= 0) throw const FormatException('Invalid node parameter');
      final raw = Uri.decodeComponent(field.substring(0, split));
      final key = raw == 'peer' && uri.scheme != 'vless'
          ? 'servername'
          : aliases[raw] ?? raw;
      var value = Uri.decodeComponent(field.substring(split + 1));
      if (query.containsKey(key) || _invalid.hasMatch(value)) {
        throw const FormatException('Invalid or duplicate node parameter');
      }
      if (const {
        'type',
        'flow',
        'security',
        'fp',
        'packetEncoding',
        'mode',
        'headerType',
        'encryption',
        'insecure',
      }.contains(key)) {
        value = value.toLowerCase();
      }
      query[key] = value;
    }
    // XBoard emits two names for the same SNI. Never choose between
    // conflicting destinations, or accept repeated values of the same key.
    if (query.remove('servername') case final String alias) {
      if (query['sni'] != null &&
          query['sni']!.toLowerCase() != alias.toLowerCase()) {
        throw const VlessOptionError(VlessIssue.serverName);
      }
      query['sni'] ??= alias;
    }
    if (uri.scheme == 'vless' || uri.scheme == 'trojan') {
      for (final key in [
        'host',
        'path',
        'headerType',
        'encryption',
        'fp',
        'alpn',
        'pqv',
        'packetEncoding',
        'authority',
        'serviceName',
        'mode',
      ]) {
        if (query[key] == '') query.remove(key);
      }
    }
    if (!const {null, '0', 'false'}.contains(query.remove('insecure'))) {
      throw const VlessOptionError(VlessIssue.security);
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
      final repeated =
          const {
            'ws',
            'grpc',
            'h2',
            'httpupgrade',
            'xhttp',
          }.contains(vm['net']) &&
          vm['type'] == vm['net'];
      if (!const [null, 2, '2'].contains(vm['v']) ||
          !const [null, '', 'none', 'tls'].contains(vm['tls']) ||
          (!repeated && !const [null, '', 'none'].contains(vm['type'])) ||
          (vm['tls'] != 'tls' &&
              ['sni', 'alpn', 'fp'].any((k) => vm[k] != null && vm[k] != '')) ||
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
    if (scheme == 'socks' || scheme == 'socks5') {
      link = TransportImport.socks(raw);
    }
    final uri = Uri.parse(link);
    final allowsQuery = const {
      'vless',
      'trojan',
      'hy2',
      'hysteria2',
      'anytls',
      'tuic',
    }.contains(scheme);
    final q = allowsQuery ? _nodeQuery(uri) : const <String, String>{};
    if ((!allowsQuery && uri.query.isNotEmpty) ||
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
              'authority',
              'mode',
              'fp',
              'pbk',
              'sid',
              'flow',
              if (scheme == 'vless') 'packetEncoding',
              'spx',
              'headerType',
            },
            'hy2' || 'hysteria2' => {'sni', 'obfs', 'obfs-password', 'alpn'},
            'anytls' => {'sni', 'alpn', 'fp'},
            'tuic' => {
              'sni',
              'alpn',
              'udp-relay-mode',
              'congestion-controller',
            },
            _ => <String>{},
          }.contains(key),
        )) {
      throw const FormatException('Unsupported share link options');
    }
    final user = Uri.decodeComponent(uri.userInfo);
    final node = <String, dynamic>{
      'name': Uri.decodeComponent(uri.fragment),
      'type': scheme == 'socks' ? 'socks5' : scheme,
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
      case 'socks':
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
        final security = q['security'] ?? (scheme == 'trojan' ? 'tls' : '');
        final plain = scheme == 'vless' && security == 'none';
        if ((!plain && !{'tls', 'reality'}.contains(security)) ||
            (plain && ['sni', 'alpn', 'fp'].any(q.containsKey)) ||
            ((q['flow'] ?? '').isNotEmpty && scheme != 'vless') ||
            (q['headerType'] ?? 'none') != 'none' ||
            (q['encryption'] ?? 'none') != 'none' ||
            (security != 'reality' &&
                (q.containsKey('pbk') ||
                    q.containsKey('sid') ||
                    q.containsKey('spx')))) {
          throw const VlessOptionError(VlessIssue.security);
        }
        node[scheme == 'vless' ? 'uuid' : 'password'] = _required(user);
        node['tls'] = !plain;
        if ((q['flow'] ?? '').isNotEmpty) node['flow'] = q['flow'];
        if (q['packetEncoding'] case final String encoding) {
          node['packet-encoding'] = encoding;
        }
        if (security == 'reality') {
          node['security'] = security;
          node['public-key'] = q['pbk'] ?? '';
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
            q['path'],
            q['host'],
            service: q['serviceName'],
            authority: q['authority'],
            mode: q['mode'],
          ),
        );
      case 'hy2':
      case 'hysteria2':
      case 'tuic':
      case 'anytls':
        if (scheme == 'hy2') node['type'] = 'hysteria2';
        if (scheme == 'tuic') {
          final colon = uri.userInfo.indexOf(':');
          if (colon < 1) {
            throw const FormatException('Missing TUIC credentials');
          }
          node['uuid'] = Uri.decodeComponent(uri.userInfo.substring(0, colon));
          node['password'] = _required(
            Uri.decodeComponent(uri.userInfo.substring(colon + 1)),
          );
        } else {
          node['password'] = _required(user);
        }
        if (q.containsKey('fp')) node['fingerprint'] = q['fp'];
        if (q.containsKey('alpn')) {
          node['alpn'] = q['alpn']!.split(',').map((s) => s.trim()).toList();
        }
        for (final key in [
          'obfs',
          'obfs-password',
          'udp-relay-mode',
          'congestion-controller',
        ]) {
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
    String? host, {
    String? service,
    String? authority,
    String? mode,
  }) {
    const invalid = VlessOptionError(VlessIssue.transport);
    final type = SubscriptionTransports.streamKind(network, xray: true);
    if (path == '') path = null;
    if (host == '') host = null;
    if (type != 'grpc' && (service != null || authority != null) ||
        type != 'grpc' && type != 'xhttp' && mode != null && mode != 'multi') {
      throw invalid;
    }
    if (type == 'tcp') {
      if (host != null || (path != null && path != '/')) throw invalid;
      return {};
    }
    if (type == 'grpc') {
      if (service != null && path != null ||
          host != null && authority != null ||
          !const {null, 'gun', 'multi'}.contains(mode)) {
        throw invalid;
      }
      final name = authority ?? host;
      if (name != null &&
          (_badHost.hasMatch(name) || _invalid.hasMatch(name))) {
        throw invalid;
      }
      return {
        'network': type,
        'grpc-opts': {
          'grpc-service-name': service ?? path ?? '',
          'authority': ?name,
          'grpc-mode': ?mode,
        },
      };
    }
    path ??= '/';
    if (path.length > 2048 ||
        !RegExp(r'^[\x21-\x7e]+$').hasMatch(path) ||
        path.contains(RegExp(r'[#\\]')) ||
        (type != 'xhttp' && !path.startsWith('/')) ||
        (type == 'xhttp' &&
            !const {
              null,
              'auto',
              'stream-one',
              'stream-up',
              'packet-up',
            }.contains(mode))) {
      throw invalid;
    }
    final hosts = host?.split(',').map((s) => s.trim()).toList();
    if (hosts != null &&
        (hosts.length > (type == 'h2' ? 32 : 1) ||
            hosts.any(
              (s) => s.isEmpty || _badHost.hasMatch(s) || _invalid.hasMatch(s),
            ))) {
      throw invalid;
    }
    return {
      'network': type,
      '$type-opts': {
        'path': path,
        if (host != null && type == 'ws') 'headers': {'Host': host},
        if (host != null && type != 'ws') 'host': type == 'h2' ? hosts : host,
        if (type == 'xhttp') 'mode': ?mode,
      },
    };
  }
}
