part of 'profile_format.dart';

/// Translate sing-box's tagged outbounds and ordered route actions. Unmapped
/// predicates must never turn a conditional route into a catch-all.
abstract final class _SingBoxProfile {
  static Map<String, dynamic> parse(Map<String, dynamic> doc) {
    _fields(doc, {'outbounds', 'route', 'log', 'dns', 'inbounds', 'endpoints'});
    final inbounds = doc['inbounds'] ?? const [];
    final endpoints = doc['endpoints'] ?? const [];
    final rawOutbounds = doc['outbounds'] ?? const [];
    if (inbounds is! List ||
        inbounds.length > 256 ||
        endpoints is! List ||
        rawOutbounds is! List ||
        rawOutbounds.length + endpoints.length > 10000 ||
        rawOutbounds.isEmpty && endpoints.isEmpty) {
      throw _unsupported;
    }
    final listeners = [
      for (final (i, raw) in inbounds.indexed)
        _listener({'tag': '$i', ..._map(raw)}),
    ];
    final outbounds = [
      for (final (i, raw) in rawOutbounds.indexed)
        <String, dynamic>{'tag': '$i', ..._map(raw)},
    ];
    final tags = <String, String>{};
    for (final outbound in outbounds) {
      final node = _map(outbound);
      final tag = _label(node['tag']);
      if (tags.containsKey(tag)) throw _unsupported;
      tags[tag] = switch (node['type']) {
        'direct' => 'DIRECT',
        'block' => 'REJECT',
        _ => tag,
      };
    }
    String target(Object? ref) => tags[_label(ref)] ?? (throw _unsupported);
    final nodes = <Map<String, dynamic>>[];
    for (final endpoint in endpoints) {
      final node = _wireguard(_map(endpoint));
      final tag = _label(node['name']);
      if (tags.containsKey(tag)) throw _unsupported;
      tags[tag] = tag;
      nodes.add(node);
    }
    final groups = <Map<String, dynamic>>[];
    for (final raw in outbounds) {
      final node = _map(raw);
      switch (node['type']) {
        case 'direct' || 'block':
          _fields(node, {'type', 'tag'});
        case 'selector' || 'urltest':
          final selector = node['type'] == 'selector';
          _fields(node, {
            'tag',
            'type',
            'outbounds',
            'interrupt_exist_connections',
            if (selector) 'default' else ...['url', 'interval', 'tolerance'],
          });
          if ((node['interrupt_exist_connections'] ?? false) != false) {
            throw _unsupported;
          }
          final members = node['outbounds'];
          if (members is! List || members.isEmpty) throw _unsupported;
          final names = members.map(target).toList();
          if (node.containsKey('default')) {
            final initial = target(node['default']);
            if (!names.remove(initial)) throw _unsupported;
            names.insert(0, initial);
          }
          final tolerance = node['tolerance'] ?? 0;
          if (tolerance is! int || tolerance < 0 || tolerance > 65535) {
            throw _unsupported;
          }
          groups.add({
            'name': node['tag'],
            'type': selector ? 'select' : 'url-test',
            'proxies': names,
            if (!selector) ...{
              if (node['url'] != null && node['url'] != '')
                'url': _text(node['url']),
              'interval': _seconds(node['interval'] ?? '3m', zero: 180),
              'tolerance': tolerance == 0 ? 50 : tolerance,
            },
          });
        default:
          nodes.add({
            ..._node(node),
            if (node.containsKey('detour'))
              'dialer-proxy': target(node['detour']),
          });
      }
    }
    final route = _map(doc['route'] ?? <String, dynamic>{});
    _fields(route, {'rules', 'final', 'rule_set'});
    final sets = _ruleSets(route['rule_set'] ?? const []);
    final references = (
      inbounds: listeners.map((l) => l['tag'] as String).toSet(),
      sets: sets.keys.toSet(),
    );
    final rules = route['rules'] ?? const [];
    if (rules is! List || rules.length > 100000) throw _unsupported;
    final result = <String>[];
    final fallback = target(route['final'] ?? tags.keys.first);
    var remaining = 32 << 20;
    var terminal = false;
    for (final raw in rules) {
      final rule = _map(raw);
      final action = rule['action'] ?? 'route';
      final destination = switch (action) {
        'route' => target(rule['outbound']),
        'reject' when !rule.containsKey('outbound') => 'REJECT',
        _ => throw _unsupported,
      };
      final condition = _condition(rule, 0, references);
      final line = _predicate(condition, destination);
      remaining -= line.length;
      if (remaining < 0) throw _unsupported;
      result.add(line);
      terminal = condition == 'MATCH';
    }
    if (!terminal) result.add('MATCH,$fallback');
    return {
      'proxies': nodes,
      'proxy-groups': groups,
      if (listeners.isNotEmpty) 'listeners': listeners,
      if (sets.isNotEmpty) 'rule-providers': sets,
      'rules': result,
      if (doc.containsKey('dns')) 'dns': _dns(_map(doc['dns'])),
    };
  }

  // The common listener validator enforces picker authority, loopback and
  // port conflicts. Do not turn a remote profile into an open local port.
  static Map<String, dynamic> _listener(Map<String, dynamic> entry) {
    _fields(entry, {
      'tag',
      'type',
      'listen',
      'listen_port',
      'users',
      'set_system_proxy',
    });
    final users = entry['users'] ?? const [];
    if (!const {'http', 'socks', 'mixed'}.contains(entry['type']) ||
        users is! List ||
        users.isNotEmpty ||
        (entry['set_system_proxy'] ?? false) != false) {
      throw _unsupported;
    }
    return {
      'tag': _label(entry['tag']),
      'type': entry['type'],
      'listen': _text(entry['listen']),
      'port': _positive(entry['listen_port']),
    };
  }

  static Map<String, dynamic> _wireguard(Map<String, dynamic> endpoint) {
    _fields(endpoint, {
      'type',
      'tag',
      'system',
      'address',
      'private_key',
      'mtu',
      'peers',
    });
    final peers = endpoint['peers'];
    if (endpoint['type'] != 'wireguard' ||
        (endpoint['system'] ?? false) != false ||
        peers is! List ||
        peers.length != 1) {
      throw _unsupported;
    }
    final peer = _map(peers.single);
    _fields(peer, {
      'address',
      'port',
      'public_key',
      'pre_shared_key',
      'allowed_ips',
      'reserved',
    });
    final addresses = endpoint['address'];
    final local = <String, String>{};
    for (final value in addresses is List ? addresses : [addresses]) {
      final address = _text(value);
      final ip = InternetAddress.tryParse(address.split('/').first);
      if (ip == null || !address.contains('/')) throw _unsupported;
      final key = ip.type == InternetAddressType.IPv4 ? 'ip' : 'ipv6';
      if (local.containsKey(key)) throw _unsupported;
      local[key] = address;
    }
    final allowed = peer['allowed_ips'];
    final routes = (allowed is List ? allowed : [allowed]).map(_text).toSet();
    // A single Corduit peer handles the entire family. A narrower prefix
    // must never be widened by translating it to a default route.
    if (local.isEmpty ||
        routes.isEmpty ||
        !const {'0.0.0.0/0', '::/0'}.containsAll(routes) ||
        local.containsKey('ip') && !routes.contains('0.0.0.0/0') ||
        local.containsKey('ipv6') && !routes.contains('::/0')) {
      throw _unsupported;
    }
    return {
      'name': _label(endpoint['tag']),
      'type': 'wireguard',
      ...local,
      'server': _text(peer['address']),
      'port': _positive(peer['port']),
      'private-key': _text(endpoint['private_key']),
      'public-key': _text(peer['public_key']),
      'preshared-key': ?peer['pre_shared_key'],
      'reserved': ?peer['reserved'],
      'mtu': ?endpoint['mtu'],
    };
  }

  static Map<String, dynamic> _ruleSets(Object? raw) {
    if (raw is! List || raw.length > 256) throw _unsupported;
    final result = <String, dynamic>{};
    for (final item in raw) {
      final set = _map(item);
      final tag = _label(set['tag']);
      if (result.containsKey(tag) || tag.contains(RegExp('[()]'))) {
        throw _unsupported;
      }
      final remote = set['type'] == 'remote';
      if (!remote && set['type'] != 'local') throw _unsupported;
      _fields(set, {
        'type',
        'format',
        'tag',
        if (remote) ...['url', 'update_interval'] else 'path',
      });
      final location = _text(set[remote ? 'url' : 'path']);
      final uri = Uri.tryParse(location);
      if (remote &&
          (uri == null ||
              !const {'https', 'http'}.contains(uri.scheme) ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty)) {
        throw _unsupported;
      }
      if (set['format'] != 'binary' &&
          (set.containsKey('format') ||
              !(uri?.path ?? location).toLowerCase().endsWith('.srs'))) {
        throw _unsupported;
      }
      result[tag] = <String, dynamic>{
        'type': remote ? 'http' : 'file',
        'format': 'srs',
        'behavior': 'classical',
        if (remote) 'url': location else 'path': location,
        if (set.containsKey('update_interval'))
          'interval': _seconds(set['update_interval']),
      };
    }
    return result;
  }

  // sing/common/network.IsPublicAddr excludes private, loopback, multicast,
  // link-local and unspecified addresses. CGNAT and documentation networks
  // are deliberately outside this list.
  static const _privateNetworks = [
    '0.0.0.0/32',
    '10.0.0.0/8',
    '127.0.0.0/8',
    '169.254.0.0/16',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '224.0.0.0/4',
    '::/128',
    '::1/128',
    'fc00::/7',
    'fe80::/10',
    'ff00::/8',
  ];

  // An IP predicate in sing-box checks addresses already available to the
  // router. Do not introduce a DNS lookup just to evaluate a rule.
  static String _predicate(String condition, [String? outbound]) {
    final suffix = outbound == null ? '' : ',$outbound';
    final ip =
        condition.startsWith('IP-CIDR,') || condition.startsWith('RULE-SET,');
    return '$condition$suffix${ip ? ',no-resolve' : ''}';
  }

  static String _logical(String op, List<String> predicates) =>
      '$op,((${predicates.map(_predicate).join('),(')}))';

  // sing-box combines all destination names and CIDRs with OR. Port lists
  // and ranges also share one disjunction. Other fields constrain the match.
  static String _condition(
    Map<String, dynamic> rule,
    int depth,
    ({Set<String> inbounds, Set<String> sets}) references,
  ) {
    if (depth > 12 ||
        depth != 0 &&
            (rule.containsKey('action') || rule.containsKey('outbound'))) {
      throw _unsupported;
    }
    final invert = rule['invert'] ?? false;
    if (invert is! bool) throw _unsupported;
    final predicates = <String>[];
    var join = 'AND';
    if (rule['type'] == 'logical') {
      _fields(rule, {'type', 'mode', 'rules', 'invert', 'action', 'outbound'});
      join = switch (rule['mode']) {
        'and' => 'AND',
        'or' => 'OR',
        _ => throw _unsupported,
      };
      final children = rule['rules'];
      if (children is! List || children.isEmpty || children.length > 4096) {
        throw _unsupported;
      }
      for (final child in children) {
        predicates.add(_condition(_map(child), depth + 1, references));
      }
    } else {
      if ((rule['type'] ?? 'default') != 'default') throw _unsupported;
      final buckets = <String, List<String>>{};
      for (final entry in rule.entries) {
        final key = entry.key;
        if (const {'type', 'action', 'outbound', 'invert'}.contains(key)) {
          continue;
        }
        final kind = switch (key) {
          'domain' => 'DOMAIN',
          'domain_suffix' => 'DOMAIN-SUFFIX',
          'domain_keyword' => 'DOMAIN-KEYWORD',
          'domain_regex' => 'DOMAIN-REGEX',
          'ip_cidr' || 'ip_is_private' => 'IP-CIDR',
          'source_ip_cidr' || 'source_ip_is_private' => 'SRC-IP-CIDR',
          'rule_set' => 'RULE-SET',
          'inbound' => 'IN-NAME',
          'auth_user' => 'IN-USER',
          'port' || 'port_range' => 'DST-PORT',
          'source_port' || 'source_port_range' => 'SRC-PORT',
          'network' => 'NETWORK',
          'process_name' => 'PROCESS-NAME',
          'process_path' => 'PROCESS-PATH',
          'process_path_regex' => 'PROCESS-PATH-REGEX',
          'protocol' => 'PROTOCOL',
          'user_id' => 'UID',
          'clash_mode' => 'PROXY-MODE',
          _ => throw _unsupported,
        };
        final bucket = kind.startsWith('DOMAIN') || kind == 'IP-CIDR'
            ? 'destination'
            : kind;
        var raw = entry.value;
        if (key == 'ip_is_private' || key == 'source_ip_is_private') {
          if (raw is! bool) throw _unsupported;
          if (!raw) continue;
          raw = _privateNetworks;
        }
        final alternatives = buckets.putIfAbsent(bucket, () => []);
        final values = raw is List ? raw : [raw];
        if (values.isEmpty || alternatives.length + values.length > 100000) {
          throw _unsupported;
        }
        for (final value in values) {
          var text = switch (kind) {
            'UID' when value is int && value >= 0 && value <= 0x7fffffff =>
              '$value',
            'UID' => throw _unsupported,
            'SRC-PORT' || 'DST-PORT' => _port(value, key.endsWith('_range')),
            _ => _label(value),
          };
          if (text.contains(RegExp('[()]')) ||
              kind == 'IN-NAME' && !references.inbounds.contains(text) ||
              kind == 'RULE-SET' && !references.sets.contains(text)) {
            throw _unsupported;
          }
          if (kind == 'NETWORK') {
            if (text != 'tcp' && text != 'udp') throw _unsupported;
            text = text.toUpperCase();
          }
          if (kind.endsWith('CIDR') && !text.contains('/')) {
            final ip = InternetAddress.tryParse(text);
            if (ip == null || text.contains('%')) throw _unsupported;
            text = '$text/${ip.type == InternetAddressType.IPv4 ? 32 : 128}';
          }
          if (kind == 'DOMAIN-SUFFIX' && text.startsWith('.')) {
            if (text.length == 1 || text.contains(RegExp(r'[?*]'))) {
              throw _unsupported;
            }
            alternatives.add('DOMAIN-WILDCARD,*$text');
          } else {
            alternatives.add('$kind,$text');
          }
        }
      }
      for (final values in buckets.values) {
        predicates.add(
          values.length == 1 ? values.single : _logical('OR', values),
        );
      }
    }
    if (predicates.isEmpty) {
      if (depth == 0 &&
          !invert &&
          rule.keys.every(
            const {'action', 'outbound', 'type', 'invert'}.contains,
          )) {
        return 'MATCH';
      }
      throw _unsupported;
    }
    final match = predicates.length == 1
        ? predicates.single
        : _logical(join, predicates);
    return invert ? _logical('NOT', [match]) : match;
  }

  static String _port(Object? value, bool range) {
    if (!range) {
      final port = _positive(value);
      if (port > 65535) throw _unsupported;
      return '$port';
    }
    final parts = _text(value).split(':');
    if (parts.length != 2 || parts.every((s) => s.isEmpty)) throw _unsupported;
    int bound(String s) => _positive(int.tryParse(s, radix: 10));
    final low = parts.first.isEmpty ? 1 : bound(parts.first);
    final high = parts.last.isEmpty ? 65535 : bound(parts.last);
    if (low > high || high > 65535) throw _unsupported;
    return low == high ? '$low' : '$low-$high';
  }

  static int _seconds(Object? value, {int? zero}) {
    final ms = _milliseconds(value);
    if (ms == 0 && zero != null) return zero;
    if (ms % 1000 != 0) throw _unsupported;
    return _positive(ms ~/ 1000);
  }

  // Corduit uses milliseconds for TUIC heartbeats but whole seconds for
  // URL tests, rule updates and idle sessions. Never truncate a deadline.
  static int _milliseconds(Object? value) {
    final text = _text(value);
    final match = RegExp(
      r'^(?:(\d{1,5})d)?(?:(\d{1,6})h)?(?:(\d{1,8})m)?(?:(\d{1,10})(?:\.(\d{1,3}))?s)?(?:(\d{1,13})ms)?$',
    ).firstMatch(text);
    if (match == null) throw _unsupported;
    int component(int i) =>
        int.tryParse(match[i] ?? '0') ?? (throw _unsupported);
    final seconds =
        component(1) * 86400 +
        component(2) * 3600 +
        component(3) * 60 +
        component(4);
    return seconds * 1000 +
        int.parse((match[5] ?? '').padRight(3, '0')) +
        component(6);
  }

  static Map<String, dynamic> _dns(Map<String, dynamic> dns) {
    _fields(dns, {'servers', 'final', 'rules'});
    final entries = dns['servers'];
    if (entries is! List || entries.isEmpty || entries.length > 64) {
      throw _unsupported;
    }
    final servers = <String, String>{};
    for (final (i, raw) in entries.indexed) {
      final entry = _map(raw);
      final tag = _label(entry['tag'] ?? '$i');
      if (servers.containsKey(tag)) throw _unsupported;
      servers[tag] = _resolver(entry);
    }
    final address =
        servers[dns['final'] ?? servers.keys.first] ?? (throw _unsupported);
    final rules = dns['rules'] ?? const [];
    if (rules is! List || rules.length > 256) throw _unsupported;
    final order = ModuleDns(const [], const []);
    for (final raw in rules) {
      final rule = _map(raw);
      _fields(rule, {'type', 'action', 'server', 'domain', 'domain_suffix'});
      final server = servers[rule['server']];
      if (server == null ||
          (rule['type'] ?? 'default') != 'default' ||
          (rule['action'] ?? 'route') != 'route' ||
          !rule.containsKey('domain') && !rule.containsKey('domain_suffix')) {
        throw _unsupported;
      }
      for (final key in ['domain', 'domain_suffix']) {
        if (!rule.containsKey(key)) continue;
        final values = rule[key] is List ? rule[key] as List : [rule[key]];
        if (values.isEmpty) throw _unsupported;
        for (final raw in values) {
          final value = _label(raw).toLowerCase();
          final subdomainsOnly =
              key == 'domain_suffix' && value.startsWith('.');
          final name = subdomainsOnly ? value.substring(1) : value;
          if (name.length > 253 ||
              !name.split('.').every(RegExp(r'^[a-z0-9_-]{1,63}$').hasMatch)) {
            throw _unsupported;
          }
          if (!subdomainsOnly) order.resolver(name, [server]);
          if (key == 'domain_suffix') order.resolver('*.$name', [server]);
        }
      }
    }
    final policy = <String, dynamic>{};
    order.writeTo(policy);
    return {
      'enable': true,
      'nameserver': [address],
      if (policy.isNotEmpty) 'nameserver-policy': policy,
    };
  }

  static String _resolver(Map<String, dynamic> entry) {
    final String address;
    if (entry.containsKey('address')) {
      _fields(entry, {'address', 'tag'});
      address = _text(entry['address']);
    } else {
      final type = _text(entry['type']);
      _fields(entry, {
        'type',
        'tag',
        'server',
        'server_port',
        if (type == 'https') 'path',
      });
      if (!const {'tls', 'https', 'quic', 'udp', 'tcp'}.contains(type)) {
        throw _unsupported;
      }
      final host = _text(entry['server']);
      if (RegExp(r'[\s/@?#\\]').hasMatch(host)) throw _unsupported;
      if (entry.containsKey('server_port') &&
          _positive(entry['server_port']) > 65535) {
        throw _unsupported;
      }
      final uri = Uri(
        scheme: type,
        host: host,
        port: entry['server_port'] as int?,
        path: type == 'https' ? _text(entry['path'] ?? '/dns-query') : null,
      );
      address = uri.toString();
    }
    return address;
  }

  static Map<String, dynamic> _node(Map<String, dynamic> node) {
    final type = _text(node['type']);
    final protocol = switch (type) {
      'socks' => switch (node['version'] ?? '5') {
        '5' => 'socks5',
        '4' => 'socks4',
        '4a' => 'socks4a',
        _ => throw _unsupported,
      },
      'shadowsocks' => 'ss',
      'vless' ||
      'vmess' ||
      'trojan' ||
      'hysteria2' ||
      'tuic' ||
      'anytls' ||
      'http' => type,
      _ => throw _unsupported,
    };
    const fields = {
      'socks': {'version', 'username', 'password'},
      'http': {'username', 'password', 'tls'},
      'shadowsocks': {'method', 'password', 'plugin', 'plugin_opts'},
      'vless': {'uuid', 'flow', 'packet_encoding', 'tls', 'transport'},
      'vmess': {
        'uuid',
        'security',
        'alter_id',
        'tls',
        'transport',
        'packet_encoding',
      },
      'trojan': {'password', 'tls', 'transport'},
      'anytls': {'password', 'tls', 'min_idle_session'},
      'hysteria2': {'password', 'up_mbps', 'down_mbps', 'obfs', 'tls'},
      'tuic': {
        'uuid',
        'password',
        'congestion_control',
        'udp_relay_mode',
        'zero_rtt_handshake',
        'tls',
      },
    };
    _fields(node, {
      'tag',
      'type',
      'server',
      'server_port',
      'network',
      'detour',
      'multiplex',
      if (type == 'socks' || type == 'shadowsocks') 'udp_over_tcp',
      if (type == 'anytls') ...[
        'idle_session_check_interval',
        'idle_session_timeout',
      ],
      if (type == 'tuic') ...['heartbeat', 'udp_over_stream'],
      if (type == 'vmess') ...['global_padding', 'authenticated_length'],
      ...fields[type]!,
    });
    for (final key in ['username', 'password']) {
      if (node.containsKey(key) && node[key] is! String) throw _unsupported;
    }
    for (final key in [
      'udp_over_stream',
      'global_padding',
      'authenticated_length',
    ]) {
      if (node.containsKey(key) && node[key] != false) throw _unsupported;
    }
    if (node.containsKey('multiplex')) {
      final mux = _map(node['multiplex']);
      _fields(mux, {'enabled'});
      if (mux['enabled'] != false) throw _unsupported;
    }
    const aliases = {
      'method': 'cipher',
      'security': 'cipher',
      'alter_id': 'alterId',
      'packet_encoding': 'packet-encoding',
      'up_mbps': 'up',
      'down_mbps': 'down',
      'congestion_control': 'congestion-controller',
      'udp_relay_mode': 'udp-relay-mode',
      'zero_rtt_handshake': 'zero-rtt-handshake',
      'min_idle_session': 'min-idle-session',
    };
    final result = <String, dynamic>{
      'name': node['tag'],
      'type': protocol,
      'server': _text(node['server']),
      'port': _positive(node['server_port']),
      for (final key in fields[type]!)
        if (node.containsKey(key) &&
            !const {
              'tls',
              'transport',
              'obfs',
              'version',
              'plugin',
              'plugin_opts',
            }.contains(key))
          (aliases[key] ?? key): node[key],
      if (protocol == 'socks4') 'version': '4',
      if (node.containsKey('heartbeat'))
        'heartbeat-interval': _milliseconds(node['heartbeat']),
      for (final key in ['idle_session_check_interval', 'idle_session_timeout'])
        if (node.containsKey(key))
          key.replaceAll('_', '-'): _seconds(node[key]),
    };
    if (node.containsKey('network')) {
      final network = node['network'];
      final list = network is List ? network : [network];
      if (!list.contains('tcp') || list.any((n) => n != 'tcp' && n != 'udp')) {
        throw _unsupported;
      }
      result['udp'] = list.contains('udp');
    }
    if (node.containsKey('udp_over_tcp')) {
      final value = node['udp_over_tcp'];
      final uot = value is bool ? {'enabled': value} : _map(value);
      _fields(uot, {'enabled', 'version'});
      final enabled = uot['enabled'] ?? false;
      final version = uot['version'] ?? 0;
      if (enabled is! bool ||
          version is! int ||
          version < 0 ||
          version > 2 ||
          enabled && (result['udp'] == false || protocol == 'socks4')) {
        throw _unsupported;
      }
      result['udp-over-tcp'] = enabled;
      if (enabled && version != 0) result['udp-over-tcp-version'] = version;
    }
    if (node.containsKey('plugin') || node.containsKey('plugin_opts')) {
      final args = node['plugin_opts'] ?? '';
      if (args is! String) throw _unsupported;
      result.addAll(TransportImport.sip003(_text(node['plugin']), args));
    }
    if (node.containsKey('obfs')) {
      final obfs = _map(node['obfs']);
      _fields(obfs, {'type', 'password'});
      result['obfs'] = _text(obfs['type']);
      result['obfs-password'] = _text(obfs['password']);
    }
    final tls = _map(node['tls'] ?? <String, dynamic>{});
    _fields(tls, {
      'enabled',
      'server_name',
      'alpn',
      'insecure',
      'disable_sni',
      'utls',
      'reality',
    });
    final enabled = tls['enabled'] ?? false;
    if (enabled is! bool || !enabled && tls.keys.any((k) => k != 'enabled')) {
      throw _unsupported;
    }
    if (const {'http', 'vmess', 'vless', 'trojan'}.contains(type)) {
      result['tls'] = enabled;
    }
    if (const {'trojan', 'anytls', 'hysteria2', 'tuic'}.contains(type) &&
        !enabled) {
      throw _unsupported;
    }
    if (tls.containsKey('server_name')) {
      result['sni'] = _text(tls['server_name']);
    }
    if (tls.containsKey('disable_sni')) {
      if (type == 'tuic') {
        result['disable-sni'] = tls['disable_sni'];
      } else if (tls['disable_sni'] != false) {
        throw _unsupported;
      }
    }
    if (tls.containsKey('insecure')) {
      result['skip-cert-verify'] = tls['insecure'];
    }
    if (tls.containsKey('alpn')) {
      result['alpn'] = tls['alpn'] is String ? [tls['alpn']] : tls['alpn'];
    }
    if (tls.containsKey('utls')) {
      final u = _map(tls['utls']);
      _fields(u, {'enabled', 'fingerprint'});
      if (u['enabled'] == true) {
        result['fingerprint'] = _text(u['fingerprint'] ?? 'chrome');
      } else if (u['enabled'] != false) {
        throw _unsupported;
      }
    }
    if (tls.containsKey('reality')) {
      final r = _map(tls['reality']);
      _fields(r, {'enabled', 'public_key', 'short_id'});
      if (r['enabled'] == true && type == 'vless') {
        result['reality-opts'] = {
          'public-key': _text(r['public_key']),
          'short-id': r['short_id'] ?? '',
        };
      } else if (r['enabled'] != false) {
        throw _unsupported;
      }
    }
    if (node.containsKey('transport')) {
      final t = _map(node['transport']);
      final transport = _text(t['type']);
      // sing-box HTTP over TLS uses the HTTP/2 tunnel. A Clash `http`
      // network would instead describe an HTTP header on a TCP stream.
      final network = transport == 'http' && enabled ? 'h2' : transport;
      result['network'] = network;
      switch (transport) {
        case 'ws' || 'httpupgrade' || 'http' when network != 'http':
          _fields(t, {
            'type',
            'path',
            'headers',
            if (network != 'ws') 'host',
            if (network == 'h2') 'method',
            if (network == 'ws') 'max_early_data',
          });
          if ((t['max_early_data'] ?? 0) != 0) throw _unsupported;
          result['$network-opts'] = {
            for (final field in ['host', 'path', 'method'])
              if (t.containsKey(field)) field: t[field],
            if (t.containsKey('headers'))
              'headers': _headers(_map(t['headers'])),
          };
        case 'grpc':
          _fields(t, {'type', 'service_name'});
          result['grpc-opts'] = {'grpc-service-name': t['service_name'] ?? ''};
        default:
          throw _unsupported;
      }
    }
    return result;
  }

  // HTTPHeader in sing-box permits a scalar or an array for each key. The
  // engine has one value per header. Never silently drop additional values.
  static Map<String, String> _headers(Map<String, dynamic> source) {
    final result = <String, String>{};
    final names = <String>{};
    for (final entry in source.entries) {
      final name = _text(entry.key);
      if (!names.add(name.toLowerCase())) throw _unsupported;
      final value = entry.value;
      result[name] = _text(
        value is List && value.length == 1 ? value.single : value,
      );
    }
    return result;
  }
}
