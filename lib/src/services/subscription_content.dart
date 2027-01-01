import 'dart:convert';

import 'package:yaml/yaml.dart';

import '../utils/bounded_bytes.dart';
import 'config_converter.dart';
import 'openvpn_import.dart';
import 'profile_download.dart';
import 'profile_format.dart';
import 'profile_yaml.dart';
import 'subscription_transports.dart';
import 'transport_import.dart';

final class SubscriptionWebPage extends FormatException {
  const SubscriptionWebPage() : super('The subscription returned a web page');
}

typedef PartialImport = ({int kept, int skipped, InvalidVlessNode first});
typedef PreparedSubscription = ({
  String content,
  String previewIndex,
  int unverifiedNodes,
  String? routeCheck,
  String? transportCheck,
  String? vpnCheck,
});

final class _ImportChecks {
  String? _routes, _transports, _vpn;
  String _preview = '';
  void preview(String value) => _preview = value;
  void routes(String value) => _routes = value;
  void transports(String value) => _transports = value;
  void vpn(String value) => _vpn = value;

  PreparedSubscription finish(String content, int unverified) => (
    content: content,
    previewIndex: _preview,
    unverifiedNodes: unverified,
    routeCheck: _routes,
    transportCheck: _transports,
    vpnCheck: _vpn,
  );
}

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
    final decoded = unpack(source).trim();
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
        final text = unpack(content);
        final checks = _ImportChecks();
        var skipped = 0;
        final PreparedSubscription prepared;
        final int kept;
        if (isLinkList(text)) {
          final (generated, count, unverified) = _links(
            text,
            onInvalidVless: () => skipped++,
            onRouteCheck: checks.routes,
            onTransportCheck: checks.transports,
          );
          kept = count;
          prepared = checks.finish(generated, unverified);
        } else {
          var allowLocal = local;
          final document = ProfileFormat.document(
            text,
            onNodeList: (nodes) {
              allowLocal = false;
              return _nodeDocument(nodes);
            },
          );
          skipped = ConfigConverter.removeInvalidVless(
            document,
            allowLocalListeners: allowLocal,
          );
          kept = (document['proxies'] as List).length;
          ConfigConverter.validateSubscriptionDocument(
            document,
            requireEveryNode: true,
            allowLocalListeners: allowLocal,
            onRouteCheck: checks.routes,
            onTransportCheck: checks.transports,
            onVpnCheck: checks.vpn,
          );
          prepared = checks.finish(
            _encodeDocument(document),
            _unverified(document),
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
    final checks = _ImportChecks();
    final (profile, unverified) = _prepare(
      content,
      allowLocalListeners: allowLocalListeners,
      onPreview: checks.preview,
      onRouteCheck: checks.routes,
      onTransportCheck: checks.transports,
      onVpnCheck: checks.vpn,
    );
    return checks.finish(profile, unverified);
  }

  /// A WebDAV upload does not have an interactive node warning.
  static String prepareForWebDav(String content) {
    final (profile, unverified) = _prepare(content, allowLocalListeners: false);
    if (unverified != 0) throw const UnverifiedSubscriptionTls();
    return profile;
  }

  static String prepare(
    String content, {
    bool allowLocalListeners = false,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
    void Function(String)? onVpnCheck,
  }) => _prepare(
    content,
    allowLocalListeners: allowLocalListeners,
    onRouteCheck: onRouteCheck,
    onTransportCheck: onTransportCheck,
    onVpnCheck: onVpnCheck,
  ).$1;

  static int _unverified(Map document) =>
      (document['proxies'] as List? ?? const [])
          .where((node) => node is Map && node['skip-cert-verify'] == true)
          .length;

  static (String, int) _prepare(
    String content, {
    required bool allowLocalListeners,
    void Function(String)? onPreview,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
    void Function(String)? onVpnCheck,
  }) {
    if (content.length > ProfileDownload.maxBytes ||
        utf8Length(content) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    content = unpack(content);
    final text = content.trim();
    if (OpenVpnImport.matches(text)) {
      content = OpenVpnImport.convert(text);
    } else if (text.startsWith('<')) {
      throw const SubscriptionWebPage();
    }
    if (text.isEmpty) {
      throw const FormatException('Expected subscription content');
    }
    if (isLinkList(text)) {
      final (generated, _, unverified) = _links(
        text,
        onRouteCheck: onRouteCheck,
        onTransportCheck: onTransportCheck,
      );
      return (generated, unverified);
    }
    // The YAML root determines whether this is a node list, including
    // indented sequences, flow syntax, leading comments and document markers.
    var generated = false;
    final document = ConfigConverter.subscriptionDocument(
      content,
      onPreview: onPreview,
      allowLocalListeners: allowLocalListeners,
      onNodeList: (nodes) {
        generated = true;
        return _nodeDocument(nodes);
      },
    );
    ConfigConverter.validateSubscriptionDocument(
      document,
      allowLocalListeners: !generated && allowLocalListeners,
      requireEveryNode: true,
      onRouteCheck: onRouteCheck,
      onTransportCheck: onTransportCheck,
      onVpnCheck: onVpnCheck,
    );
    if (generated) {
      content = _encodeDocument(document);
    }
    return (content, _unverified(document));
  }

  static String unpack(String content) {
    if (content.length > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    final text = content.trim();
    return !text.contains(':') &&
            !text.startsWith('{') &&
            !text.startsWith('[') &&
            !text.startsWith('<') &&
            !ProfileFormat.isSurge(text) &&
            !OpenVpnImport.matches(text)
        ? _decode(text)
        : content;
  }

  /// Accept a single Clash node or a list of nodes from the manual editor.
  /// Keep group names local and preserve the order of the supplied endpoints.
  static String customNodes(String text, String label) {
    final source = text.trim();
    if (source.isEmpty ||
        text.length > ProfileDownload.maxBytes ||
        utf8Length(text) > ProfileDownload.maxBytes) {
      throw const FormatException('Invalid custom node document');
    }
    if (isLinkList(source) ||
        OpenVpnImport.matches(source) ||
        !source.contains(':') && !source.startsWith('{')) {
      return source;
    }
    // Trimming only the first line changes the indentation of YAML lists.
    final value = profileYamlValue(loadProfileYaml(text), proxyNodes: true);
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
    final doc = _nodeDocument(input);
    ConfigConverter.validateSubscriptionDocument(doc, requireEveryNode: true);
    return _encodeDocument(doc);
  }

  static Map<String, dynamic> _nodeDocument(Object? input) {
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
    return <String, dynamic>{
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
  }

  static String _encodeDocument(Map<String, dynamic> doc) {
    final result = jsonEncode(doc);
    if (utf8Length(result) > ProfileDownload.maxBytes) {
      throw const SubscriptionTooLarge();
    }
    return result;
  }

  static bool isLinkList(String text) => isNode(
    LineSplitter.split(text)
        .map((s) => s.trim())
        .firstWhere(
          (s) => s.isNotEmpty && !s.startsWith('#'),
          orElse: () => '',
        ),
  );

  static final _whitespace = RegExp(r'\s+');

  static String _decode(String input) {
    const chunkSize = 32768;
    try {
      if (input.length <= chunkSize) {
        final compact = input.replaceAll(_whitespace, '');
        return utf8.decode(base64.decode(base64.normalize(compact)));
      }
      // A subscription can be several MiB of folded Base64. Both decoders
      // keep their partial sequences so only the result spans the full file.
      final output = StringBuffer();
      final decoder = base64.decoder.startChunkedConversion(
        utf8.decoder.startChunkedConversion(
          StringConversionSink.fromStringSink(output),
        ),
      );
      var length = 0;
      var padded = false;
      var escape = '';
      for (var i = 0; i < input.length; i += chunkSize) {
        final end = (i + chunkSize).clamp(0, input.length);
        var part = escape + input.substring(i, end).replaceAll(_whitespace, '');
        escape = '';
        if (part.contains('%')) {
          // Base64.normalize also accepts percent-escaped alphabet symbols.
          final last = part.lastIndexOf('%');
          if (last + 3 > part.length) {
            escape = part.substring(last);
            part = part.substring(0, last);
          }
          part = Uri.decodeComponent(part);
          if (part.contains('%')) throw const SubscriptionEncoding();
        }
        if (part.isEmpty) continue;
        length += part.length;
        padded = part.endsWith('=');
        decoder.add(part);
      }
      if (escape.isNotEmpty) throw const SubscriptionEncoding();
      if (!padded && length % 4 != 0) decoder.add('=' * (4 - length % 4));
      decoder.close();
      return output.toString();
    } on FormatException {
      throw const SubscriptionEncoding();
    } on ArgumentError {
      throw const SubscriptionEncoding();
    }
  }

  static (String, int, int) _links(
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
          utf8Length(encoded) + utf8Length(member) + (members.isEmpty ? 0 : 2);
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
    final document = jsonDecode(generated) as Map<String, dynamic>;
    ConfigConverter.validateSubscriptionDocument(
      document,
      requireEveryNode: true,
      onRouteCheck: onRouteCheck,
      onTransportCheck: onTransportCheck,
    );
    return (generated, members.length, _unverified(document));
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
      'skip-cert-verify': 'insecure',
      'congestion_control': 'congestion-controller',
      'congestion_controller': 'congestion-controller',
      'udp_relay_mode': 'udp-relay-mode',
      'disable_sni': 'disable-sni',
      'zero_rtt_handshake': 'reduce-rtt',
      'zero-rtt-handshake': 'reduce-rtt',
      'heartbeat_interval': 'heartbeat-interval',
      'idle_session_check_interval': 'idle-session-check-interval',
      'idle_session_timeout': 'idle-session-timeout',
      'min_idle_session': 'min-idle-session',
      'up_mbps': 'up',
      'down_mbps': 'down',
      'up-mbps': 'up',
      'down-mbps': 'down',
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
    if (!const {null, '0', '1', 'true', 'false'}.contains(query['insecure'])) {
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
      final body = _decode(raw.split('#').first);
      final vm = jsonDecode(body) as Map;
      // Do not let JSON's last-key-wins behavior hide repeated TLS settings.
      try {
        if (loadYaml(body) is! Map) {
          throw const FormatException('Invalid VMess');
        }
      } on YamlException {
        throw const FormatException('Invalid VMess');
      }
      const verifyKeys = {
        'allowInsecure',
        'allow_insecure',
        'insecure',
        'skip-cert-verify',
        'skipCertVerify',
      };
      final provided = verifyKeys.where(vm.containsKey);
      if (provided.length > 1) {
        throw const FormatException('Conflicting VMess TLS settings');
      }
      final skip = provided.isEmpty
          ? null
          : switch (vm[provided.single]) {
              true || 1 || '1' || 'true' => true,
              false || 0 || '0' || 'false' => false,
              _ => throw const FormatException('Invalid VMess TLS setting'),
            };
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
        'name':
            vm['ps'] ??
            (raw.contains('#')
                ? Uri.decodeComponent(raw.substring(raw.indexOf('#') + 1))
                : null),
        'type': scheme,
        'server': vm['add'],
        'port': vm['port'],
        'uuid': _required(vm['id']),
        'alterId': 0,
        'cipher': vm['scy'] == null || vm['scy'] == '' ? 'auto' : vm['scy'],
        'tls': vm['tls'] == 'tls',
        'skip-cert-verify': ?skip,
        if (vm['sni'] != null && vm['sni'] != '') 'servername': vm['sni'],
        if (vm['fp'] != null && vm['fp'] != '') 'fingerprint': vm['fp'],
        if (vm['alpn'] != null && vm['alpn'] != '')
          'alpn': vm['alpn'] is List
              ? (vm['alpn'] as List).cast<String>()
              : (vm['alpn'] as String).split(',').map((s) => s.trim()).toList(),
        ...streamTransport(vm['net'] ?? 'tcp', vm['path'], vm['host']),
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
      'ss',
      'vless',
      'trojan',
      'hy2',
      'hysteria2',
      'anytls',
      'tuic',
    }.contains(scheme);
    final q = allowsQuery ? _nodeQuery(uri) : const <String, String>{};
    final insecure = allowsQuery && scheme != 'ss'
        ? q.remove('insecure')
        : null;
    if ((!allowsQuery && uri.query.isNotEmpty) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        q.keys.any(
          (key) => !switch (scheme) {
            'ss' => {'plugin'},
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
            'hy2' || 'hysteria2' => {
              'sni',
              'obfs',
              'obfs-password',
              'alpn',
              'up',
              'down',
            },
            'anytls' => {
              'sni',
              'alpn',
              'fp',
              'idle-session-check-interval',
              'idle-session-timeout',
              'min-idle-session',
            },
            'tuic' => {
              'sni',
              'alpn',
              'udp-relay-mode',
              'congestion-controller',
              'disable-sni',
              'reduce-rtt',
              'heartbeat-interval',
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
      if (insecure != null)
        'skip-cert-verify': insecure == 'true' || insecure == '1',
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
        if (q['plugin'] case final String spec) {
          final split = spec.indexOf(';');
          node.addAll(
            TransportImport.sip003(
              split < 0 ? spec : spec.substring(0, split),
              split < 0 ? '' : spec.substring(split + 1),
            ),
          );
        }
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
          streamTransport(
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
          'up',
          'down',
        ]) {
          if (q.containsKey(key)) node[key] = q[key];
        }
        for (final key in ['disable-sni', 'reduce-rtt']) {
          if (q[key] case final String raw) {
            node[key] = switch (raw.toLowerCase()) {
              '1' || 'true' => true,
              '0' || 'false' => false,
              _ => throw const FormatException('Invalid transport flag'),
            };
          }
        }
        for (final key in [
          'heartbeat-interval',
          'idle-session-check-interval',
          'idle-session-timeout',
          'min-idle-session',
        ]) {
          if (q[key] case final String raw) {
            node[key] =
                int.tryParse(raw, radix: 10) ??
                (throw const FormatException('Invalid session parameter'));
          }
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

  static Map<String, dynamic> streamTransport(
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
