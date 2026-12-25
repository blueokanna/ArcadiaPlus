import 'dart:convert';
import 'dart:io' show InternetAddress, Platform;

import 'package:yaml/yaml.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/encrypted_dns_policy.dart';
import 'package:arcadiaplus/src/services/dns_transport_compatibility.dart';
import 'package:arcadiaplus/src/services/rule_catalog.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_transports.dart';

/// Parsed proxy information for UI display
class ParsedProxy {
  final String name;
  final String type;
  final String? server;
  final int? port;
  final Map<String, dynamic> options;

  ParsedProxy({
    required this.name,
    required this.type,
    this.server,
    this.port,
    this.options = const {},
  });

  String get engineType =>
      ConfigConverter.proxyTypeMapping[type.toLowerCase()] ??
      type.toLowerCase();

  bool get supportsHttpProbe => !const {
    'masque',
    'shadowtls',
    ...ConfigConverter.ipTunnelProtocols,
  }.contains(engineType);

  String get displayType {
    switch (type.toLowerCase()) {
      case 'ss':
      case 'shadowsocks':
        return 'Shadowsocks';
      case 'vmess':
        return 'VMess';
      case 'vless':
        return 'VLESS';
      case 'trojan':
        return 'Trojan';
      case 'hysteria2':
      case 'hy2':
        return 'Hysteria2';
      case 'tuic':
        return 'TUIC';
      case 'wireguard':
        return 'WireGuard';
      case 'http':
        return options['tls'] == true || options['security'] == 'tls'
            ? 'HTTPS'
            : 'HTTP';
      case 'masque':
      case 'connect-udp':
        return 'MASQUE · UDP';
      case 'connect-ip':
        return 'MASQUE · IP';
      case 'snell':
        return 'Snell · TCP';
      case 'shadowsocksr':
      case 'ssr':
        return 'ShadowsocksR · TCP';
      case 'hy1':
      case 'hysteria1':
      case 'hysteria':
        return 'Hysteria 1 · TCP';
      case 'naive':
      case 'naiveproxy':
      case 'naive-proxy':
      case 'naive+https':
        return 'NaiveProxy';
      case 'socks4':
      case 'socks4a':
      case 'socks4-a':
        return const {'4', 'socks4'}.contains(options['version']?.toString())
            ? 'SOCKS4'
            : 'SOCKS4a';
      case 'socks5':
      case 'socks':
        return 'SOCKS5';
      case 'ikev2':
      case 'ike':
      case 'ipsec':
      case 'ipsec-ikev2':
        return 'IKEv2';
      case 'sstp':
        return 'SSTP';
      case 'openvpn':
        return 'OpenVPN';
      case 'anytls':
        return 'AnyTLS';
      case 'gost':
      case 'gost-relay':
        return 'GOST Relay';
      case 'ssh':
        return 'SSH';
      case 'mieru':
        return 'Mieru';
      case 'shadowquic':
        return 'ShadowQUIC';
      case 'tailscale':
      case 'ts':
        return 'Tailscale';
      case 'easytier':
      case 'et':
        return 'EasyTier';
      case 'shadowtls':
      case 'shadow-tls':
        return 'ShadowTLS';
      default:
        return type;
    }
  }
}

/// Parsed proxy group for UI display
class ParsedProxyGroup {
  bool get isRelay => type.toLowerCase() == 'relay';

  final String name;
  final String type;
  final List<String> proxies;
  final String? url;
  final int? interval;
  final String? icon;

  ParsedProxyGroup({
    required this.name,
    required this.type,
    required this.proxies,
    this.url,
    this.interval,
    this.icon,
  });

  String get displayType {
    switch (type.toLowerCase()) {
      case 'select':
        return '手动选择';
      case 'url-test':
        return '自动选择';
      case 'fallback':
        return '故障转移';
      case 'load-balance':
        return '负载均衡';
      case 'smart':
        return '智能选择';
      case 'relay':
        return '链式代理';
      default:
        return type;
    }
  }
}

/// Parsed Clash config for UI display
class ParsedClashConfig {
  final List<ParsedProxy> proxies;
  final List<ParsedProxyGroup> proxyGroups;
  final Map<String, dynamic> general;
  final Map<String, dynamic> dns;
  final List<String> rules;

  ParsedClashConfig({
    required this.proxies,
    required this.proxyGroups,
    required this.general,
    required this.dns,
    required this.rules,
  });
}

/// Converts Clash YAML configuration to ArcadiaPlus JSON format
class ConfigConverter {
  static const ipTunnelProtocols = {
    'wireguard',
    'openvpn',
    'connect-ip',
    'ikev2',
    'sstp',
    'tailscale',
    'easytier',
  };

  /// Whether the running engine includes the Corduit 0.4.8 protocol and
  /// routing fixes. The engine reports versions as `Corduit vX.Y.Z`, but the
  /// parser accepts a plain semantic version as well for tests and diagnostics.
  static bool supportsCorduit048(String version) {
    return _supportsCorduit(version, 8);
  }

  static bool _supportsCorduit(String version, int patch) {
    final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(version);
    if (match == null) return false;
    final minimum = [0, 4, patch];
    for (var i = 0; i < minimum.length; i++) {
      final part = int.tryParse(match.group(i + 1)!);
      if (part == null) return false;
      if (part != minimum[i]) return part > minimum[i];
    }
    return true;
  }

  /// Keep credentials, the DNS policy and the rule table out of the node page.
  static ParsedClashConfig parseProxyConfig(String yamlContent) =>
      _parseClashConfig(yamlContent, nodesOnly: true);

  static void validateSubscription(
    String yamlContent, {
    bool requireEveryNode = false,
    void Function(String)? onRouteCheck,
    void Function(String)? onTransportCheck,
  }) {
    final document = loadYaml(yamlContent);
    if (document is! Map ||
        !['proxies', 'proxy-groups', 'rules'].any(
          (key) => document[key] is List && (document[key] as List).isNotEmpty,
        )) {
      throw const FormatException(
        'Subscription did not return a Clash profile',
      );
    }
    // Imports can be offline. Check references against declared providers here,
    // then require their actual files when preparing a replacement or starting.
    final config = RuleCatalog.expand(_convertToMap(document) as Map);
    final (nodes, outbounds) = _extractOutbounds(
      config,
      strict: true,
      portable: true,
    );
    final variants = SubscriptionTransports();
    for (final node in nodes) {
      final type = node['outbound_type'] as String;
      final options = node['options'] as Map<String, dynamic>;
      variants.add(type, options);
    }
    if (onTransportCheck != null && variants.isNotEmpty) {
      // The linked library decides which protocol options it understands.
      // A synthetic endpoint avoids sending subscription secrets to a probe.
      final probe = convertClashYaml(
        'rules: ["MATCH,REJECT"]',
        androidVpn: false,
      );
      final endpoints = probe['outbounds'] as List;
      endpoints.addAll(variants.probes());
      onTransportCheck(jsonEncode(probe));
    }
    if (requireEveryNode &&
        (config['proxies'] as List).any(
          (node) => !outbounds.contains(node['name']),
        )) {
      throw const FormatException('Unsupported subscription node');
    }
    final providers = (config['rule-providers'] as Map).keys
        .cast<String>()
        .toSet();
    RuleCatalog.requireAvailable(config, providers);
    final routing = _extractRouting(
      config,
      availableOutbounds: outbounds,
      availableRuleSets: providers,
      strict: true,
    );
    if (onRouteCheck != null) {
      // Ask the actual linked engine to compile version-dependent predicates.
      // Keep providers, real destinations and credentials out of this check.
      final predicates = <Map<String, dynamic>>[];
      void collect(List entries) {
        for (final entry in entries.cast<Map>()) {
          final kind = entry['rule_type'] ?? entry['type'];
          if (const {
            'wasm',
            'script',
            'process_name_regex',
            'process_path_regex',
          }.contains(kind)) {
            predicates.add({
              'rule_type': kind,
              'payload': entry['payload'],
              'outbound': 'REJECT',
            });
          }
          if (entry['rules'] case final List nested) collect(nested);
        }
      }

      collect(routing.rules);
      for (final rules in routing.subRules.values) {
        collect(rules);
      }
      if (predicates.isNotEmpty || routing.scripts.isNotEmpty) {
        final check = convertClashYaml(
          'rules: ["MATCH,REJECT"]',
          androidVpn: false,
        );
        check['rules'] = [...predicates, ...check['rules'] as List];
        if (routing.scripts.isNotEmpty) check['wasm_scripts'] = routing.scripts;
        onRouteCheck(jsonEncode(check));
      }
    }
  }

  static void _checkSubscriptionIdentity(
    String type,
    Map<String, dynamic> options,
  ) {
    if (!const {'ikev2', 'sstp', 'tailscale', 'openvpn'}.contains(type)) return;
    if (type == 'tailscale' &&
        const {
          'state',
          'state-file',
          'stateFile',
          'mesh-inbound',
        }.any(options.containsKey)) {
      throw const FormatException(
        'Subscription cannot select local tailnet state or services',
      );
    }
    for (final field in _certificateFields) {
      if (!options.containsKey(field)) continue;
      if (type == 'tailscale' &&
          const {'private-key', 'privateKey'}.contains(field)) {
        continue;
      }
      final value = options[field];
      if (value is! String || !value.trimLeft().startsWith('-----BEGIN ')) {
        throw const FormatException(
          'Subscription certificates and keys require inline PEM',
        );
      }
    }
  }

  static Map<String, dynamic> _nodeConfig(Map document) => {
    for (final key in ['proxies', 'proxy-groups'])
      key: _convertToMap(document[key]),
  };

  /// Checks only DNS, using the same boundary as runtime conversion. This can
  /// run before startup without downloading rule sets or exposing node secrets.
  static void validateDns(String yamlContent, DnsSettings settings) {
    effectiveDns(yamlContent, settings);
  }

  /// Use the same DNS policy for a stopped Android dashboard without starting
  /// the engine, binding ports, or downloading rules from the profile.
  static Map<String, dynamic> effectiveDns(
    String? yamlContent,
    DnsSettings settings,
  ) {
    final parsed = yamlContent == null
        ? const <String, dynamic>{}
        : loadYaml(yamlContent);
    if (parsed is! Map) {
      throw const FormatException('The profile must contain a YAML mapping.');
    }
    // Avoid materializing a second copy of the rule table and all credentials
    // when a stopped dashboard or a download needs only the resolver policy.
    return _extractDnsConfig(parsed, strict: true, dnsSettings: settings);
  }

  /// Match EngineResolver's default country filter on explicit fallback DNS.
  static bool dnsNeedsGeoIp(Object? dns) {
    if (dns is! Map) return false;
    final fallback = dns['fallback'];
    final filter = dns['fallback_filter'];
    return fallback is List &&
        fallback.isNotEmpty &&
        (filter is! Map || filter['geoip'] != false);
  }

  /// Parse Clash YAML config for UI display
  static ParsedClashConfig parseClashConfig(String yamlContent) =>
      _parseClashConfig(yamlContent, nodesOnly: false);

  static ParsedClashConfig _parseClashConfig(
    String yamlContent, {
    required bool nodesOnly,
  }) {
    try {
      final yamlMap = loadYaml(yamlContent);
      if (yamlMap is! Map) {
        throw const FormatException('The profile must contain a YAML mapping.');
      }
      final config = _nodeConfig(yamlMap);
      // Use the same filtered members and synthetic GLOBAL as the native
      // document. A saved selection must refer to a member the engine can use.
      final (outbounds, _) = _extractOutbounds(config, strict: true);
      final metadata = <String, Map>{
        for (final key in ['proxies', 'proxy-groups'])
          for (final entry in config[key] as List? ?? const [])
            if (entry is Map) entry['name'] as String: entry,
      };
      final proxies = <ParsedProxy>[];
      final proxyGroups = <ParsedProxyGroup>[];
      for (final outbound in outbounds) {
        final name = outbound['tag'] as String;
        if (name == 'DIRECT' || name == 'REJECT') continue;
        final raw = metadata[name];
        final options = outbound['options'] as Map<String, dynamic>;
        final type = outbound['outbound_type'] as String;
        if (_groupTypes.containsValue(type)) {
          proxyGroups.add(
            ParsedProxyGroup(
              name: name,
              type: type == 'loadbalance' && options['strategy'] == 'smart'
                  ? 'smart'
                  : _groupTypes.keys.firstWhere(
                      (key) => _groupTypes[key] == type,
                    ),
              proxies: options['outbounds'] as List<String>,
              url: options['url']?.toString(),
              interval: options['interval'] as int?,
              icon: raw?['icon']?.toString(),
            ),
          );
        } else {
          proxies.add(
            ParsedProxy(
              name: name,
              type: raw!['type'].toString(),
              server: outbound['server'] as String?,
              port: outbound['port'] as int?,
              options: !nodesOnly
                  ? options
                  : switch (type) {
                      'http'
                          when options['tls'] == true ||
                              options['security'] == 'tls' =>
                        const {'tls': true},
                      'socks4'
                          when const {
                            '4',
                            'socks4',
                          }.contains(options['version']) =>
                        const {'version': '4'},
                      _ => const {},
                    },
            ),
          );
        }
      }

      return ParsedClashConfig(
        proxies: proxies,
        proxyGroups: proxyGroups,
        general: nodesOnly
            ? const {}
            : {
                for (final key in [
                  'port',
                  'socks-port',
                  'mixed-port',
                  'allow-lan',
                  'mode',
                  'log-level',
                ])
                  key: yamlMap[key],
              },
        dns: !nodesOnly && yamlMap['dns'] != null
            ? _convertToMap(yamlMap['dns']) as Map<String, dynamic>
            : <String, dynamic>{},
        rules: nodesOnly
            ? const []
            : (yamlMap['rules'] as List? ?? const [])
                  .map(RuleCatalog.routingLine)
                  .toList(),
      );
    } catch (e) {
      throw Exception('Failed to parse config: $e');
    }
  }

  /// Convert Clash YAML config to ArcadiaPlus JSON config
  /// If generalSettings is provided, it will override the port settings from YAML
  ///
  /// [ruleProviderPaths] maps a `rule-providers` name onto the local file the
  /// `RuleProviderService` has already downloaded and normalised. Providers
  /// without a local copy may be omitted for offline previews. Runtime callers
  /// must set [requireCompleteRules] so missing data cannot change routing.
  static String convertClashYamlToJson(
    String yamlContent, {
    GeneralSettings? generalSettings,
    DnsSettings? dnsSettings,
    DomainFilterSettings? domainFilter,
    String? recursiveDnsAddress,
    List<String> systemDnsServers = const [],
    Map<String, String>? ruleProviderPaths,
    bool requireCompleteRules = false,
    bool? androidVpn,
    void Function(String message)? onWarning,
  }) => jsonEncode(
    convertClashYaml(
      yamlContent,
      generalSettings: generalSettings,
      dnsSettings: dnsSettings,
      domainFilter: domainFilter,
      recursiveDnsAddress: recursiveDnsAddress,
      systemDnsServers: systemDnsServers,
      ruleProviderPaths: ruleProviderPaths,
      requireCompleteRules: requireCompleteRules,
      androidVpn: androidVpn,
      onWarning: onWarning,
    ),
  );

  /// Keep the converted tree available to the worker that builds the snapshot.
  static Map<String, dynamic> convertClashYaml(
    String yamlContent, {
    GeneralSettings? generalSettings,
    DnsSettings? dnsSettings,
    DomainFilterSettings? domainFilter,
    String? recursiveDnsAddress,
    List<String> systemDnsServers = const [],
    Map<String, String>? ruleProviderPaths,
    bool requireCompleteRules = false,
    bool? androidVpn,
    void Function(String message)? onWarning,
  }) {
    try {
      final yamlMap = loadYaml(yamlContent);
      if (yamlMap == null) {
        throw Exception('Empty YAML content');
      }

      final parsed = _convertToMap(yamlMap);
      final config = RuleCatalog.expand(parsed as Map);
      return _convertClashToArcadiaPlus(
        config,
        generalSettings: generalSettings,
        dnsSettings: dnsSettings,
        domainFilter: domainFilter,
        recursiveDnsAddress: recursiveDnsAddress,
        systemDnsServers: systemDnsServers,
        ruleProviderPaths: ruleProviderPaths,
        requireCompleteRules: requireCompleteRules,
        androidVpn: androidVpn ?? Platform.isAndroid,
        onWarning: onWarning,
      );
    } catch (e) {
      throw Exception('Failed to convert config: $e');
    }
  }

  /// Convert YamlMap to regular Map recursively
  static dynamic _convertToMap(dynamic value) {
    // A small YAML document can expand into a huge tree via nested aliases.
    var remaining = 1 << 21;
    var remainingText = 32 << 20;
    void countText(String text) {
      remainingText -= text.length;
      if (remainingText < 0) {
        throw const FormatException('Expanded profile text exceeds 32 MiB');
      }
    }

    dynamic convert(dynamic item, int depth) {
      if (--remaining < 0 || depth > 64) {
        throw const FormatException('Profile structure exceeds its limits');
      }
      if (item is Map) {
        final result = <String, dynamic>{};
        for (final entry in item.entries) {
          final key = entry.key.toString();
          countText(key);
          if (result.containsKey(key)) {
            throw const FormatException(
              'Duplicate configuration key after YAML conversion',
            );
          }
          result[key] = convert(entry.value, depth + 1);
        }
        return result;
      }
      if (item is List) {
        return [for (final child in item) convert(child, depth + 1)];
      }
      if (item is String) countText(item);
      return item;
    }

    return convert(value, 0);
  }

  /// Convert Clash config format to ArcadiaPlus config format
  static Map<String, dynamic> _convertClashToArcadiaPlus(
    Map<String, dynamic> clash, {
    GeneralSettings? generalSettings,
    DnsSettings? dnsSettings,
    DomainFilterSettings? domainFilter,
    String? recursiveDnsAddress,
    List<String> systemDnsServers = const [],
    Map<String, String>? ruleProviderPaths,
    bool requireCompleteRules = false,
    required bool androidVpn,
    void Function(String message)? onWarning,
  }) {
    final (outbounds, availableOutbounds) = _extractOutbounds(
      clash,
      strict: requireCompleteRules,
      onWarning: onWarning,
    );
    // The FFI accepts options as a JSON string. Keep them typed until this boundary.
    for (final outbound in outbounds) {
      outbound['options'] = jsonEncode(outbound['options']);
    }

    final (ruleProviders, availableRuleSets) = _extractRuleProviders(
      clash,
      localPaths: ruleProviderPaths,
      onWarning: onWarning,
    );
    if (requireCompleteRules) {
      RuleCatalog.requireAvailable(clash, availableRuleSets);
    }

    final general = _extractGeneralConfig(
      clash,
      generalSettings: generalSettings,
      onWarning: onWarning,
    );
    final protectAndroidDns =
        androidVpn && dnsSettings?.requireEncryptedDns == true;
    final routing = _extractRouting(
      clash,
      availableOutbounds: availableOutbounds,
      availableRuleSets: availableRuleSets,
      strict: requireCompleteRules,
      onWarning: onWarning,
    );
    if (androidVpn) {
      final interception =
          dnsSettings?.effectiveTunDnsMode ?? TunDnsMode.hijack;
      general['tun'] = {
        'dns_mode': interception.name,
        if (interception == TunDnsMode.hijack ||
            interception == TunDnsMode.native)
          'dns_hijack': ['any:53'],
      };
    }
    final config = <String, dynamic>{
      'general': general,
      'dns': _extractDnsConfig(
        clash,
        strict: requireCompleteRules,
        dnsSettings: dnsSettings,
        recursiveDnsAddress: recursiveDnsAddress,
        systemDnsServers: systemDnsServers,
        onWarning: onWarning,
      ),
      'inbounds': _extractInbounds(
        clash,
        general['bind_address'] as String,
        generalSettings: generalSettings,
      ),
      'outbounds': outbounds,
      'rules': routing.rules,
      if (routing.subRules.isNotEmpty) 'sub_rules': routing.subRules,
      if (routing.scripts.isNotEmpty) 'wasm_scripts': routing.scripts,
      'rule_providers': ruleProviders,
    };
    if (protectAndroidDns || domainFilter?.applies == true) {
      _applyPriorityRules(
        config,
        domainFilter,
        general['mode'] as String,
        blockExternalDns: protectAndroidDns,
      );
    }
    return config;
  }

  static String withDomainFilter(
    String configJson,
    DomainFilterSettings filter, {
    required String mode,
  }) {
    if (!filter.applies) return configJson;
    final config = jsonDecode(configJson) as Map<String, dynamic>;
    _applyPriorityRules(config, filter, mode);
    return jsonEncode(config);
  }

  static void _applyPriorityRules(
    Map<String, dynamic> config,
    DomainFilterSettings? filter,
    String mode, {
    bool blockExternalDns = false,
  }) {
    // Native Direct and Global skip the rule table. These fallbacks preserve
    // their routing when the engine evaluates the domain filter in Rule mode.
    final modeFallback = switch (mode) {
      'direct' => 'DIRECT',
      'global' => 'GLOBAL',
      _ => null,
    };
    final general = (config['general'] ??= <String, dynamic>{}) as Map;
    general['mode'] = 'rule';
    config['rules'] = [
      if (blockExternalDns)
        for (final port in ['53', '853'])
          {'rule_type': 'dst_port', 'payload': port, 'outbound': 'REJECT'},
      if (filter?.applies == true)
        for (final pattern in filter!.patterns)
          {
            'rule_type': pattern.startsWith('*.') ? 'domain_suffix' : 'domain',
            'payload': pattern.startsWith('*.')
                ? pattern.substring(2)
                : pattern,
            'outbound': 'REJECT',
          },
      if (modeFallback != null)
        {'rule_type': 'match', 'payload': '', 'outbound': modeFallback},
      ...?config['rules'] as List?,
    ];
  }

  /// Builds the engine's `rule_providers` section from the profile and the
  /// local copies the rule provider service produced.
  ///
  /// The engine is always handed `type: file` providers: it loads them from
  /// disk in one synchronous step, so an unreachable rule source can never
  /// fail or stall engine start-up. Returns the provider list together with
  /// the set of names that are actually backed by a file, so `RULE-SET` rules
  /// referencing a missing provider can be dropped instead of failing
  /// validation inside the engine.
  static (List<Map<String, dynamic>>, Set<String>) _extractRuleProviders(
    Map<String, dynamic> clash, {
    Map<String, String>? localPaths,
    void Function(String message)? onWarning,
  }) {
    final source = clash['rule-providers'];
    if (source is! Map) {
      return (const <Map<String, dynamic>>[], const <String>{});
    }

    final providers = <Map<String, dynamic>>[];
    final ready = <String>{};

    for (final entry in source.entries) {
      final name = entry.key.toString();
      if (entry.value is! Map) {
        throw FormatException('Rule provider "$name" is not a mapping');
      }
      final config = Map<String, dynamic>.from(entry.value as Map);
      final type = (config['type'] ?? 'http').toString().toLowerCase();
      final behavior = (config['behavior'] ?? 'classical')
          .toString()
          .toLowerCase();
      if (type != 'http' && type != 'file' && type != 'inline') {
        throw FormatException('Unsupported rule provider type: $type');
      }
      if (!const {'domain', 'ipcidr', 'classical'}.contains(behavior)) {
        throw FormatException('Unsupported rule provider behavior: $behavior');
      }
      if (type == 'http' && (config['url']?.toString().isEmpty ?? true)) {
        throw FormatException('Rule provider "$name" needs a url');
      }
      if (type == 'file' && (config['path']?.toString().isEmpty ?? true)) {
        throw FormatException('Rule provider "$name" needs a path');
      }

      final localPath = localPaths?[name];
      if (localPath == null) {
        onWarning?.call(
          'Rule provider "$name" has no local copy; its rules are inactive '
          'until the rule set is downloaded.',
        );
        continue;
      }

      ready.add(name);
      providers.add({
        'name': name,
        'type': 'file',
        'behavior': behavior,
        'path': localPath,
        // The engine re-reads a local provider on this interval. Refreshed
        // rule sets land on a new content-addressed path, so a real update is
        // picked up on the next reload rather than this timer; the floor
        // keeps a profile that declares a tiny interval from making the
        // background updater spin.
        'interval': _providerInterval(config['interval']),
      });
    }

    return (providers, ready);
  }

  static int _providerInterval(Object? declared) {
    const floor = 600;
    const fallback = 86400;
    final value = declared is int
        ? declared
        : int.tryParse(declared?.toString() ?? '');
    if (value == null) return fallback;
    return value < floor ? floor : value;
  }

  static Map<String, dynamic> _extractGeneralConfig(
    Map<String, dynamic> clash, {
    GeneralSettings? generalSettings,
    void Function(String message)? onWarning,
  }) {
    // Use generalSettings if provided, otherwise fall back to YAML values.
    // The HTTP port is not read here: it reaches the engine as an inbound, built
    // by `_extractInbounds` from the same setting.
    final socksPort = generalSettings?.socksPort ?? clash['socks-port'];
    final mixedPort = generalSettings?.mixedPort ?? clash['mixed-port'];
    final allowLan = generalSettings?.allowLan ?? clash['allow-lan'] ?? false;
    final ipv6 = generalSettings?.ipv6 ?? clash['ipv6'] ?? false;
    final tcpConcurrent =
        generalSettings?.tcpConcurrent ?? clash['tcp-concurrent'] ?? false;
    final authentication = <Map<String, String>>[];
    for (final credential in (clash['authentication'] as List? ?? const [])) {
      if (credential is! String) {
        throw const FormatException('Invalid inbound proxy credential');
      }
      final separator = credential.indexOf(':');
      if (separator <= 0 || separator == credential.length - 1) {
        throw const FormatException(
          'Inbound proxy authentication needs a username and password',
        );
      }
      authentication.add({
        'username': credential.substring(0, separator),
        'password': credential.substring(separator + 1),
      });
    }
    final loopback = ipv6 ? '::1' : '127.0.0.1';
    var bindAddress =
        (generalSettings?.bindAddress ?? clash['bind-address'] ?? '*')
            as String;
    if (bindAddress == '*') {
      bindAddress = allowLan ? (ipv6 ? '::' : '0.0.0.0') : loopback;
    }
    if (InternetAddress.tryParse(bindAddress)?.isLoopback != true &&
        (!allowLan || authentication.isEmpty)) {
      if (allowLan) {
        onWarning?.call(
          'LAN proxy access requires inbound authentication. The listener is limited to loopback.',
        );
      }
      bindAddress = loopback;
    }

    final mode = _normaliseMode(
      generalSettings?.mode ?? clash['mode'],
      onWarning: onWarning,
    );
    final logLevel = _normaliseLogLevel(
      generalSettings?.logLevel ?? clash['log-level'],
      onWarning: onWarning,
    );

    // `port`, `redir-port` and `tproxy-port` are deliberately not sent. The
    // HTTP, SOCKS and mixed ports reach the engine as real inbounds instead, and
    // the transparent-proxy ports have no implementation to reach at all — a
    // field read by nothing is how a settings screen ends up lying.
    for (final legacy in ['redir-port', 'tproxy-port']) {
      if (clash[legacy] != null) {
        onWarning?.call(
          '$legacy is not supported: this engine has no transparent-proxy '
          'inbound, so the setting has no effect.',
        );
      }
    }

    return {
      'socks_port': socksPort,
      'mixed_port': mixedPort,
      'authentication': authentication.isEmpty ? null : authentication,
      'allow_lan': allowLan,
      'bind_address': bindAddress,
      'mode': mode,
      'log_level': logLevel,
      'ipv6': ipv6,
      'tcp_concurrent': tcpConcurrent,
      'external_controller':
          generalSettings?.externalController ?? clash['external-controller'],
      'external_ui': generalSettings?.externalUi ?? clash['external-ui'],
      'secret': generalSettings?.secret ?? clash['secret'],
    };
  }

  /// Builds the engine's `dns` section.
  ///
  /// Two sources exist and one has to win: the profile's own `dns` block, or
  /// the app's DNS settings once the user turns on "override DNS". The switch
  /// is what makes the choice explicit instead of silently preferring one.
  ///
  /// [systemDnsServers] is the platform's own resolver list, read by
  /// `SystemDnsService` when "append system DNS" is on. The engine has no such
  /// key, so the setting is expressed by appending: a machine that reaches its
  /// local resolvers but not a public DoH endpoint keeps working.
  static Map<String, dynamic> _extractDnsConfig(
    Map clash, {
    bool strict = false,
    DnsSettings? dnsSettings,
    String? recursiveDnsAddress,
    List<String> systemDnsServers = const [],
    void Function(String message)? onWarning,
  }) {
    final override = dnsSettings != null && dnsSettings.overrideDns;
    final rawProfileDns = _convertToMap(clash['dns']);
    final profileDns = rawProfileDns is Map
        ? Map<String, dynamic>.from(rawProfileDns)
        : const <String, dynamic>{};
    final dns = override ? const <String, dynamic>{} : profileDns;

    final configured = override
        ? dnsSettings.nameservers
        : _toStringList(dns['nameserver']);
    final effectiveConfigured = configured.isEmpty
        ? EncryptedDnsPolicy.defaults
        : configured;

    final withSystemDns = <String>[...effectiveConfigured];
    for (final server
        in dnsSettings?.requireEncryptedDns == true
            ? const <String>[]
            : systemDnsServers) {
      if (!withSystemDns.contains(server)) withSystemDns.add(server);
    }

    final recursive =
        recursiveDnsAddress != null &&
        !(dnsSettings?.requireEncryptedDns ?? false);
    final nameservers = recursive
        ? [recursiveDnsAddress, ...withSystemDns]
        : withSystemDns;

    final fallback = override
        ? dnsSettings.fallback
        : _toStringList(dns['fallback']);

    final policy = <String, List<String>>{};
    final rawPolicy = profileDns['nameserver-policy'];
    if (profileDns.isEmpty &&
        !override &&
        !recursive &&
        RuleCatalog.usesDefaultProviders(clash)) {
      const publicResolvers = [
        'https://1.1.1.1/dns-query',
        'https://8.8.8.8/dns-query',
      ];
      for (final site in RuleCatalog.proxySites) {
        policy['+.$site'] = publicResolvers;
      }
      for (final host in RuleCatalog.proxyHosts) {
        policy[host] = publicResolvers;
      }
    }
    if (rawPolicy is Map) {
      rawPolicy.forEach((key, value) {
        final servers = _toStringList(value);
        if (servers.isNotEmpty || dnsSettings?.requireEncryptedDns == true) {
          policy[key.toString()] = servers;
        }
      });
    }

    final defaultNameserver = <String>[];
    if (override) {
      for (final entry in dnsSettings.bootstrap) {
        final address = entry.trim();
        if (address.isNotEmpty && !defaultNameserver.contains(address)) {
          defaultNameserver.add(address);
        }
      }
    }
    for (final entry
        in override &&
                dnsSettings.requireEncryptedDns &&
                defaultNameserver.isNotEmpty
            ? const <String>[]
            : _toStringList(profileDns['default-nameserver'])) {
      if (!defaultNameserver.contains(entry)) defaultNameserver.add(entry);
    }
    final fallbackFilter = _extractFallbackFilter(dns['fallback-filter']);
    final fakeIpRange = dns['fake-ip-range'];
    final fakeIpFilter = _toStringList(dns['fake-ip-filter']);
    final fakeIpTtl = _toPositiveInt(dns['fake-ip-ttl']);
    final cacheSize = _toPositiveInt(dns['cache-size']);
    final useHosts = dns['use-hosts'];
    final hosts = useHosts == false
        ? const <String, String>{}
        : _extractHosts(dns['hosts']);

    final result = <String, dynamic>{
      'enable': override ? dnsSettings.enable : (dns['enable'] ?? true),
      'listen': override
          ? dnsSettings.listen
          : (dns['listen'] ?? '127.0.0.1:53'),
      'nameservers': nameservers,
      'fallback': fallback,
      if (defaultNameserver.isNotEmpty) 'default_nameserver': defaultNameserver,
      'fallback_filter': ?fallbackFilter,
      'enhanced_mode': _normaliseDnsMode(
        override ? dnsSettings.dnsMode : dns['enhanced-mode'],
        onWarning: onWarning,
      ),
      'nameserver_policy': policy,
      if (fakeIpRange is String && fakeIpRange.trim().isNotEmpty)
        'fake_ip_range': fakeIpRange.trim(),
      if (fakeIpFilter.isNotEmpty) 'fake_ip_filter': fakeIpFilter,
      'fake_ip_ttl': ?fakeIpTtl,
      'cache_size': ?cacheSize,
      if (useHosts is bool) 'use_hosts': useHosts,
      if (hosts.isNotEmpty) 'hosts': hosts,
    };
    final compatible = strict
        ? DnsTransportCompatibility.apply(
            result,
            onWarning: onWarning,
            isolateUnsupportedPolicy: dnsSettings?.requireEncryptedDns == true,
          )
        : result;
    return dnsSettings?.requireEncryptedDns == true ||
            dnsSettings?.preferEncryptedDns == true
        ? EncryptedDnsPolicy.apply(
            compatible,
            strict: dnsSettings!.requireEncryptedDns,
            subscription: true,
            customUpstreams: override && dnsSettings.bootstrap.isNotEmpty,
            onWarning: onWarning,
          )
        : compatible;
  }

  /// The engine's spelling of a routing mode.
  ///
  /// Profiles are not consistent about case (`mode: Rule` is common in
  /// subscriptions), and the engine's vocabulary is exact — a value it cannot
  /// read fails the *whole* config, so the conversion has to land on one of
  /// the three words it knows. An unknown value is reported and the profile
  /// keeps mihomo's default instead of being sent something that would be
  /// rejected outright.
  static String _normaliseMode(
    Object? raw, {
    void Function(String message)? onWarning,
  }) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case '':
      case 'rule':
        return 'rule';
      case 'global':
        return 'global';
      case 'direct':
        return 'direct';
      case 'script':
        onWarning?.call(
          'mode: script has no equivalent in this engine; rule matching is '
          'used instead.',
        );
        return 'rule';
      default:
        onWarning?.call(
          'mode: "$raw" is not a mode this engine knows; rule matching is used '
          'instead.',
        );
        return 'rule';
    }
  }

  /// The engine's spelling of a log level.
  ///
  /// Clash writes `warning`, hand-edited configs write `warn`, and either may
  /// arrive capitalised; the engine accepts `warning` and `warn`, so the value
  /// is lowercased and an unknown level falls back to `info` with a reason.
  static String _normaliseLogLevel(
    Object? raw, {
    void Function(String message)? onWarning,
  }) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case '':
      case 'info':
      case 'debug':
      case 'error':
      case 'silent':
        return value.isEmpty ? 'info' : value;
      case 'warning':
      case 'warn':
        return 'warning';
      default:
        onWarning?.call(
          'log-level: "$raw" is not a level this engine knows; info is used '
          'instead.',
        );
        return 'info';
    }
  }

  /// The engine's spelling of a DNS mode.
  ///
  /// Three vocabularies name two behaviours: mihomo writes `redir-host` (and
  /// accepts `normal` for the same thing), this app's own settings offer both
  /// spellings, and the engine knows `normal` and `fake-ip`. Everything that
  /// means "answer with real addresses" becomes `normal`, everything that
  /// means "answer with addresses from the fake pool" becomes `fake-ip`, and a
  /// value that means neither is reported and left to the engine's default —
  /// an unreadable value here fails the whole config, which is how a working
  /// profile would otherwise stop starting.
  static String _normaliseDnsMode(
    Object? raw, {
    void Function(String message)? onWarning,
  }) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case '':
        return DnsSettings.defaultMode;
      case 'normal':
      case 'redir-host':
      case 'redir_host':
      case 'redir':
        return 'normal';
      case 'fake-ip':
      case 'fakeip':
      case 'fake_ip':
        return 'fake-ip';
      default:
        onWarning?.call(
          'dns.enhanced-mode: "$raw" is not a mode this engine knows; real '
          'addresses (normal) are used instead.',
        );
        return 'normal';
    }
  }

  /// mihomo's `fallback-filter`, in the engine's spelling.
  ///
  /// `null` when the profile declares none: the engine then keeps its own
  /// default, which mirrors mihomo's (`geoip: true` / `geoip-code: CN`), rather
  /// than being handed a half-filled object this layer invented.
  static Map<String, dynamic>? _extractFallbackFilter(Object? raw) {
    if (raw is! Map) return null;
    final filter = <String, dynamic>{};
    final geoip = raw['geoip'];
    if (geoip is bool) filter['geoip'] = geoip;
    final geoipCode = raw['geoip-code'];
    if (geoipCode != null && geoipCode.toString().trim().isNotEmpty) {
      filter['geoip_code'] = geoipCode.toString().trim();
    }
    final ipcidr = _toStringList(raw['ipcidr']);
    if (ipcidr.isNotEmpty) filter['ipcidr'] = ipcidr;
    final domain = _toStringList(raw['domain']);
    if (domain.isNotEmpty) filter['domain'] = domain;
    return filter.isEmpty ? null : filter;
  }

  /// A positive integer, or null when the value is absent or nonsense.
  ///
  /// `cache-size: 0` would be a cache that never stores anything, which is a
  /// mistake rather than a setting, so it is treated as absent.
  static int? _toPositiveInt(Object? value) {
    final parsed = value is int ? value : int.tryParse('${value ?? ''}');
    if (parsed == null || parsed < 1) {
      return null;
    }
    return parsed;
  }

  /// The profile's `hosts` block, one string per name.
  ///
  /// Clash accepts a bare string or a list as the value, and a name-to-name
  /// alias. Every shape is forwarded as written: the engine keeps the entries
  /// it can use and reports the ones it cannot, which is better than this layer
  /// deciding for it and losing an entry silently.
  static Map<String, String> _extractHosts(Object? value) {
    if (value is! Map) {
      return const {};
    }
    final hosts = <String, String>{};
    value.forEach((key, entry) {
      if (key is! String || key.trim().isEmpty) {
        return;
      }
      final candidates = _toStringList(entry);
      if (candidates.isEmpty) {
        return;
      }
      hosts[key.trim()] = candidates.first;
    });
    return hosts;
  }

  /// Clash accepts a single server as a bare string wherever a list is also
  /// valid (`nameserver: 223.5.5.5`, `nameserver-policy: {a.com: 1.1.1.1}`).
  /// Normalizing both shapes here keeps scalar entries from being dropped.
  static List<String> _toStringList(Object? value) {
    if (value is String) {
      return value.isEmpty ? const [] : [value];
    }
    if (value is List) {
      return value
          .map((entry) => entry.toString())
          .where((entry) => entry.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static List<Map<String, dynamic>> _extractInbounds(
    Map<String, dynamic> clash,
    String bindAddress, {
    GeneralSettings? generalSettings,
  }) {
    final inbounds = <Map<String, dynamic>>[];

    final httpPort = generalSettings?.httpPort ?? clash['port'];
    final socksPort = generalSettings?.socksPort ?? clash['socks-port'];
    final mixedPort = generalSettings?.mixedPort ?? clash['mixed-port'];

    // HTTP inbound
    if (httpPort != null) {
      inbounds.add({
        'inbound_type': 'http',
        'tag': 'http-in',
        'listen': bindAddress,
        'port': httpPort,
        'options': '{}',
      });
    }

    // SOCKS inbound
    if (socksPort != null) {
      inbounds.add({
        'inbound_type': 'socks5',
        'tag': 'socks-in',
        'listen': bindAddress,
        'port': socksPort,
        'options': '{}',
      });
    }

    // Mixed inbound
    if (mixedPort != null) {
      inbounds.add({
        'inbound_type': 'mixed',
        'tag': 'mixed-in',
        'listen': bindAddress,
        'port': mixedPort,
        'options': '{}',
      });
    }

    // If no inbounds defined, add default mixed port
    if (inbounds.isEmpty) {
      inbounds.add({
        'inbound_type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'port': 7897,
        'options': '{}',
      });
    }

    return inbounds;
  }

  static const _groupTypes = {
    'select': 'selector',
    'url-test': 'urltest',
    'fallback': 'fallback',
    'load-balance': 'loadbalance',
    'smart': 'loadbalance',
    // Older engines used only the first member of `relay`. The new wire
    // spelling makes those builds refuse the route before opening a socket.
    'relay': 'relay-chain',
  };

  static String _outboundName(Map entry) {
    final name = entry['name'];
    if (name is! String || name.trim().isEmpty || _hasControlByte(name)) {
      throw const FormatException('Each proxy and group needs a valid name');
    }
    return name;
  }

  /// Converts `proxies` and `proxy-groups` into corduit outbounds.
  ///
  /// Returns the outbounds plus every tag the finished config declares.
  /// A proxy whose protocol corduit cannot build is dropped, and because
  /// corduit's validator rejects dangling references, group members and
  /// rule targets are filtered against that tag set.
  static (List<Map<String, dynamic>>, Set<String>) _extractOutbounds(
    Map<String, dynamic> clash, {
    bool strict = false,
    bool portable = false,
    void Function(String message)? onWarning,
  }) {
    final outbounds = <Map<String, dynamic>>[];
    final names = <String>{'DIRECT', 'REJECT'};
    final proxies = clash['proxies'] as List? ?? [];
    final proxyGroups = clash['proxy-groups'] as List? ?? [];

    // Add DIRECT and REJECT first
    outbounds.add({
      'outbound_type': 'direct',
      'tag': 'DIRECT',
      'server': null,
      'port': null,
      'options': const <String, dynamic>{},
    });

    outbounds.add({
      'outbound_type': 'reject',
      'tag': 'REJECT',
      'server': null,
      'port': null,
      'options': const <String, dynamic>{},
    });

    // Convert proxies
    for (final proxy in proxies) {
      if (proxy is Map<String, dynamic>) {
        final proxyMap = proxy;
        final proxyType =
            proxyMap['type']?.toString().toLowerCase() ?? 'unknown';
        final name = _outboundName(proxyMap);
        if (name == 'GLOBAL' || !names.add(name)) {
          throw FormatException('Duplicate or reserved proxy name: "$name"');
        }
        final mappedType = _mapProxyType(proxyType);
        // Check the original document before filtering unsupported nodes.
        // Stored subscriptions can be reloaded by a newer engine.
        if (portable) {
          _checkSubscriptionIdentity(mappedType ?? proxyType, proxyMap);
        }

        if (mappedType == null) {
          onWarning?.call(
            'Proxy "$name" was excluded because "$proxyType" is unsupported.',
          );
          continue;
        }
        if (mappedType == 'shadowsocks') {
          final plugin =
              proxyMap['plugin']?.toString().trim().toLowerCase() ?? '';
          if (plugin.isNotEmpty && !_shadowsocksPlugins.contains(plugin)) {
            onWarning?.call(
              'Proxy "$name" requests the Shadowsocks plugin "$plugin", '
              'which this engine does not implement; the node was dropped. '
              'Implemented plugins: obfs (simple-obfs), v2ray-plugin '
              '(websocket), shadow-tls (v3).',
            );
            continue;
          }
          final pluginProblem = _shadowsocksPluginProblem(plugin, proxyMap);
          if (pluginProblem != null) {
            onWarning?.call(
              'Proxy "$name" $pluginProblem The node was excluded.',
            );
            continue;
          }

          final cipherProblem = _shadowsocksCipherProblem(
            proxyMap['cipher'] ?? proxyMap['method'],
          );
          if (cipherProblem != null) {
            onWarning?.call(
              'Proxy "$name" $cipherProblem The node was excluded.',
            );
            continue;
          }
        }

        if (proxyMap.containsKey('dialer-proxy') ||
            proxyMap.containsKey('dialer_proxy') ||
            proxyMap.containsKey('detour')) {
          throw FormatException(
            'Proxy "$name" needs an explicit relay group for ordered hops',
          );
        }
        if (mappedType == 'socks4') {
          const allowed = {
            'type',
            'name',
            'server',
            'port',
            'username',
            'user-id',
            'version',
            'udp',
          };
          final id = proxyMap['user-id'] ?? proxyMap['username'] ?? '';
          final version = proxyMap['version']?.toString() ?? '4a';
          if (proxyMap.keys.any((k) => !allowed.contains(k)) ||
              (proxyMap.containsKey('username') &&
                  proxyMap.containsKey('user-id')) ||
              id is! String ||
              _hasControlByte(id) ||
              utf8.encode(id).length > 255 ||
              !const {'4', 'socks4', '4a', 'socks4a'}.contains(version) ||
              (proxyType != 'socks4' &&
                  const {'4', 'socks4'}.contains(version)) ||
              (proxyMap.containsKey('udp') && proxyMap['udp'] != false)) {
            throw FormatException('Invalid SOCKS4/4a options for "$name"');
          }
        }
        if (mappedType == 'naive') {
          const allowed = {
            'type',
            'name',
            'server',
            'port',
            'username',
            'user',
            'password',
            'tls',
            'sni',
            'server-name',
            'alpn',
            'udp',
          };
          final user = proxyMap['username'] ?? proxyMap['user'];
          final password = proxyMap['password'];
          final alpn = proxyMap['alpn'];
          final sni = proxyMap['sni'] ?? proxyMap['server-name'];
          if (proxyMap.keys.any((key) => !allowed.contains(key)) ||
              (proxyMap.containsKey('sni') &&
                  proxyMap.containsKey('server-name')) ||
              (sni != null &&
                  (sni is! String ||
                      sni.trim().isEmpty ||
                      _hasControlByte(sni))) ||
              (proxyMap.containsKey('username') &&
                  proxyMap.containsKey('user')) ||
              (user == null) != (password == null) ||
              (user != null &&
                  (user is! String ||
                      user.contains(':') ||
                      user.isEmpty ||
                      _hasControlByte(user) ||
                      password is! String ||
                      password.isEmpty ||
                      _hasControlByte(password))) ||
              (proxyMap.containsKey('tls') && proxyMap['tls'] != true) ||
              (proxyMap.containsKey('udp') && proxyMap['udp'] != false) ||
              (alpn != null &&
                  (alpn is! List || alpn.length != 1 || alpn.first != 'h2'))) {
            throw FormatException(
              'NaiveProxy "$name" requires verified TLS, h2, TCP and paired credentials',
            );
          }
        }
        // Remove common fields for options
        final options = Map<String, dynamic>.from(proxyMap);
        if (mappedType == 'socks4' && options['version'] != null) {
          options['version'] = options['version'].toString();
        }
        options.remove('name');
        // Clash names the node with `name`. Corduit reserves `tag` on the
        // outbound itself. Preserve nested protocol fields with the same name.
        if (options.containsKey('tag') && options.remove('tag') != name) {
          onWarning?.call(
            'Proxy "$name" uses its Clash name. Its extra tag was ignored.',
          );
        }
        options.remove('type');
        options.remove('server');
        options.remove('port');
        if (const {'vless', 'vmess', 'trojan'}.contains(mappedType)) {
          _normaliseV2rayOptions(options, name);
        }
        final server = proxyMap['server'];
        final port = proxyMap['port'] == null
            ? switch (mappedType) {
                'ikev2' => 500,
                'sstp' => 443,
                _ => null,
              }
            : int.tryParse(proxyMap['port'].toString());
        if (strict && proxyMap['port'] != null && port == null) {
          throw FormatException('Proxy "$name" needs a valid port');
        }
        if (const {
          'snell',
          'hysteria',
          'hysteria2',
          'tuic',
          'shadowsocksr',
          'masque',
          'connect-ip',
          'wireguard',
          'ikev2',
          'sstp',
          'tailscale',
          'easytier',
          'shadowtls',
        }.contains(mappedType)) {
          if (!_validateExtendedOptions(
            mappedType,
            options,
            server,
            port,
            name,
          )) {
            final message =
                'Proxy "$name" has incomplete or unsupported $mappedType options.';
            onWarning?.call('$message The node was excluded.');
            continue;
          }
        }
        if (strict && !_hasValidEndpoint(mappedType, server, port, options)) {
          throw FormatException('Proxy "$name" needs a valid server and port');
        }

        outbounds.add({
          'outbound_type': mappedType,
          'tag': name,
          'server': server?.toString(),
          'port': port,
          'options': options,
        });
      } else if (strict) {
        throw const FormatException('Each proxy must be a mapping');
      }
    }

    final declared = <String>{'DIRECT', 'REJECT'};
    final leaves = <String, Map<String, dynamic>>{};
    for (final outbound in outbounds) {
      declared.add(outbound['tag'] as String);
      leaves[outbound['tag'] as String] = outbound;
    }
    final globalMembers = outbounds
        .where(
          (item) =>
              item['outbound_type'] != 'direct' &&
              item['outbound_type'] != 'reject',
        )
        .map((item) => item['tag'] as String)
        .toList(growable: false);
    for (final group in proxyGroups) {
      if (group is! Map) {
        if (strict) {
          throw const FormatException('Each proxy group must be a mapping');
        }
        continue;
      }
      final groupName = _outboundName(group);
      if (!names.add(groupName)) {
        throw FormatException(
          'Duplicate or reserved proxy group: "$groupName"',
        );
      }
      declared.add(groupName);
    }

    final hasGlobal = declared.contains('GLOBAL');
    declared.add('GLOBAL');

    // Convert proxy groups to selector outbounds
    for (final group in proxyGroups) {
      if (group is Map<String, dynamic>) {
        final groupMap = group;
        final groupType =
            groupMap['type']?.toString().toLowerCase() ?? 'select';
        final name = groupMap['name'] as String;
        final use = groupMap['use'];
        if (use != null && (use is! List || use.isNotEmpty)) {
          // This converter supplies static outbounds only. Dropping `use`
          // could leave DIRECT as the only member of a subscription group.
          final message =
              'Proxy group "$name" requires an unsupported proxy provider';
          if (strict) throw FormatException(message);
          onWarning?.call(message);
        }
        final rawMembers = groupMap['proxies'] ?? const [];
        if (rawMembers is! List ||
            rawMembers.any((e) => e is! String || e.trim().isEmpty)) {
          throw FormatException(
            'Proxy group "$name" needs a list of non-empty member names',
          );
        }

        final members = <String>[];
        for (final member in rawMembers.cast<String>()) {
          if (declared.contains(member)) {
            members.add(member);
          } else {
            onWarning?.call(
              'Proxy group "$name" references "$member", which the config does '
              'not declare as a usable outbound; the member was dropped.',
            );
          }
        }

        if (groupType.trim() == 'relay-chain' ||
            (groupType.trim() == 'relay' && groupType != 'relay')) {
          throw FormatException(
            'Use type relay for ordered proxy group "$name"',
          );
        }
        final outboundType = _groupTypes[groupType] ?? 'selector';
        if (!_groupTypes.containsKey(groupType)) {
          onWarning?.call(
            'Proxy group "$name" uses manual selection because "$groupType" is unsupported.',
          );
        }

        // Build options map for group
        if (strict && members.isEmpty) {
          throw FormatException(
            'Proxy group "$name" has no usable members; refusing to replace it with DIRECT.',
          );
        }
        if (strict &&
            members.length != rawMembers.length &&
            (outboundType == 'relay-chain' ||
                (members.first == 'DIRECT' && rawMembers.first != 'DIRECT'))) {
          throw FormatException(
            'Missing members would change the route of proxy group "$name"',
          );
        }
        if (outboundType == 'relay-chain') {
          if (members.length != rawMembers.length ||
              members.length < 2 ||
              members.length > 8 ||
              members.toSet().length != members.length ||
              groupMap.containsKey('use') ||
              groupMap['include-all'] == true ||
              groupMap['include-all-proxies'] == true ||
              groupMap['include-all-providers'] == true) {
            throw FormatException(
              'Relay "$name" requires 2 to 8 distinct static proxy hops',
            );
          }
          for (final (i, tag) in members.indexed) {
            final hop = leaves[tag];
            final options = hop?['options'] as Map? ?? const {};
            final type = hop?['outbound_type'];
            final valid = switch (type) {
              'socks5' =>
                (options['tls'] ?? false) == false &&
                    !options.containsKey('security'),
              'socks4' => const {
                null,
                '4a',
                'socks4a',
              }.contains(options['version']),
              'shadowsocks' => _shadowsocksHop(options),
              'snell' || 'shadowsocksr' || 'mieru' => true,
              'gost-relay' => i == 0 || options['tls'] != true,
              'http' =>
                (!options.containsKey('tls') || options['tls'] is bool) &&
                    (!options.containsKey('security') ||
                        (options['security'] == 'tls' &&
                            options['tls'] != false)) &&
                    (i == 0 ||
                        (options['tls'] != true &&
                            options['security'] != 'tls')),
              'naive' => i == 0,
              'connect-ip' || 'openvpn' || 'sstp' =>
                i == 0 &&
                    _ipTunnelAcceptsHop(
                      leaves[members[1]]?['server'] as String?,
                    ),
              'wireguard' || 'ikev2' =>
                i == 0 &&
                    _ipTunnelAcceptsHop(
                      leaves[members[1]]?['server'] as String?,
                      localAddress: type == 'wireguard'
                          ? options['local-address'] as String? ?? '10.0.0.2'
                          : _ikev2AddressFields
                                    .map((key) => options[key])
                                    .whereType<String>()
                                    .firstOrNull ??
                                '',
                    ),
              _ => false,
            };
            if (!valid) {
              throw FormatException(
                'Unsupported relay hop ${i + 1} in "$name"',
              );
            }
          }
        }
        final optionsMap = <String, dynamic>{
          'outbounds': members.isEmpty ? const ['DIRECT'] : members,
        };
        if (groupMap['url'] != null) {
          optionsMap['url'] = groupMap['url'];
        }
        // corduit reads exactly these probe options, with the units the profile
        // already uses: `interval` in seconds, `timeout` and `tolerance` in
        // milliseconds, `strategy` as one of the supported names below. Dropping
        // them is not neutral — a `url-test` without its tolerance flaps between
        // two nodes a millisecond apart, and every switch costs the client a
        // fresh handshake.
        _forwardIntegerOption(
          name,
          groupMap,
          optionsMap,
          'interval',
          onWarning,
        );
        if (outboundType == 'urltest' ||
            outboundType == 'fallback' ||
            outboundType == 'loadbalance') {
          _forwardIntegerOption(
            name,
            groupMap,
            optionsMap,
            'timeout',
            onWarning,
          );
        }
        if (outboundType == 'urltest') {
          _forwardIntegerOption(
            name,
            groupMap,
            optionsMap,
            'tolerance',
            onWarning,
          );
        }
        if (outboundType == 'loadbalance') {
          if (groupType == 'smart' && groupMap.containsKey('strategy')) {
            throw FormatException(
              'Smart group "$name" already selects a strategy',
            );
          }
          final strategy = groupType == 'smart'
              ? 'smart'
              : groupMap['strategy'];
          if (strategy is String &&
              _loadBalanceStrategies.contains(strategy.trim().toLowerCase())) {
            optionsMap['strategy'] = strategy.trim().toLowerCase();
            if (optionsMap['strategy'] == 'smart' && groupMap['urls'] != null) {
              optionsMap['urls'] = groupMap['urls'];
            }
          } else if (strategy != null) {
            onWarning?.call(
              'Proxy group "$name" asks for load-balance strategy "$strategy", '
              'which corduit cannot read; the group rotates round-robin. '
              'Supported: ${_loadBalanceStrategies.join(', ')}.',
            );
          }
        }

        outbounds.add({
          'outbound_type': outboundType,
          'tag': name,
          'server': null,
          'port': null,
          'options': optionsMap,
        });
      }
    }

    if (strict && proxies.isNotEmpty && globalMembers.isEmpty) {
      throw const FormatException('The profile contains no usable proxy nodes');
    }
    if (!hasGlobal) {
      outbounds.add({
        'outbound_type': 'selector',
        'tag': 'GLOBAL',
        'server': null,
        'port': null,
        'options': <String, dynamic>{
          'outbounds': globalMembers.isEmpty ? const ['REJECT'] : globalMembers,
        },
      });
    }
    return (outbounds, declared);
  }

  // Normalize aliases before serialization. Never forward an option that the
  // selected transport would ignore, especially TLS and UDP requests.
  // The native wire format takes canonical options. Match Corduit's Clash
  // importer when the app has already split nodes from their routing groups.
  static void _normaliseV2rayOptions(
    Map<String, dynamic> options,
    String name,
  ) {
    const aliases = {
      'client-fingerprint': 'fingerprint',
      'grpcSettings': 'grpc-opts',
      'wsSettings': 'ws-opts',
      'xhttpSettings': 'xhttp-opts',
    };
    for (final MapEntry(key: alias, value: canonical) in aliases.entries) {
      if (!options.containsKey(alias)) continue;
      if (options.containsKey(canonical)) {
        throw FormatException('Conflicting $canonical options for "$name"');
      }
      options[canonical] = options.remove(alias);
    }

    if (!options.containsKey('reality-opts')) return;
    final reality = options.remove('reality-opts');
    const keys = {'public-key', 'short-id'};
    if (reality is! Map ||
        options.containsKey('security') ||
        keys.any(options.containsKey) ||
        reality['public-key'] is! String ||
        reality.entries.any(
          (entry) => !keys.contains(entry.key) || entry.value is! String,
        )) {
      throw FormatException(
        'Invalid or conflicting REALITY options for "$name"',
      );
    }
    options.addAll({
      'security': 'reality',
      'public-key': reality['public-key'],
      if (reality.containsKey('short-id')) 'short-id': reality['short-id'],
    });
  }

  static bool _validateExtendedOptions(
    String type,
    Map<String, dynamic> options,
    Object? server,
    int? port,
    String name,
  ) {
    Never invalid() => throw FormatException(
      'Invalid or unsupported $type options for "$name"',
    );
    void alias(String key, List<String> alternatives) {
      for (final other in alternatives) {
        if (!options.containsKey(other)) continue;
        if (options.containsKey(key)) invalid();
        options[key] = options.remove(other);
      }
    }

    void checkKeys(Set<String> fields, {Set<String> nonText = const {}}) {
      for (final entry in options.entries) {
        if (!fields.contains(entry.key)) invalid();
        final value = entry.value;
        if (!nonText.contains(entry.key) &&
            (value is! String || value.isEmpty || _hasControlByte(value))) {
          invalid();
        }
      }
    }

    if (type != 'snell' &&
        options.containsKey('udp') &&
        options.remove('udp') !=
            const {
              'masque',
              'connect-ip',
              'tuic',
              'hysteria2',
              'wireguard',
            }.contains(type)) {
      invalid();
    }
    if (type == 'wireguard') {
      final hasIp = options.containsKey('ip');
      final hasIpv6 = options.containsKey('ipv6');
      alias('private-key', ['privateKey']);
      alias('public-key', ['publicKey', 'peer-public-key']);
      alias('preshared-key', ['presharedKey', 'pre-shared-key']);
      alias('local-address', ['localAddress', 'ip', 'ipv6']);
      checkKeys(
        {'private-key', 'public-key', 'preshared-key', 'local-address', 'mtu'},
        nonText: {'mtu'},
      );
      for (final field in ['private-key', 'public-key', 'preshared-key']) {
        final value = options[field];
        if (value == null && field == 'preshared-key') continue;
        if (value is! String ||
            !RegExp(r'^[A-Za-z0-9+/]{43}=$').hasMatch(value)) {
          invalid();
        }
        final bytes = base64Decode(value);
        if (bytes.length != 32 ||
            base64Encode(bytes) != value ||
            (field != 'preshared-key' && bytes.every((byte) => byte == 0))) {
          invalid();
        }
      }
      final parts = (options['local-address'] as String? ?? '10.0.0.2').split(
        '/',
      );
      final ip = InternetAddress.tryParse(parts.first);
      if (ip == null ||
          ip.isLoopback ||
          ip.isMulticast ||
          ip.rawAddress.every((n) => n == 0) ||
          (ip.rawAddress.length == 4 && ip.rawAddress.every((n) => n == 255)) ||
          parts.length > 2 ||
          parts.first.contains('%')) {
        invalid();
      }
      final ipv6 = ip.rawAddress.length == 16;
      if ((hasIp && ipv6) || (hasIpv6 && !ipv6)) invalid();
      if (parts.length == 2) {
        final bits = int.tryParse(parts.last);
        if (bits == null ||
            bits < 0 ||
            bits > (ipv6 ? 128 : 32) ||
            !RegExp(r'^\d+$').hasMatch(parts.last)) {
          invalid();
        }
      }
      final mtu = options.containsKey('mtu') ? options['mtu'] : 1420;
      if (mtu is! int || mtu < (ipv6 ? 1280 : 576) || mtu > 65472) invalid();
      return true;
    }
    if (type == 'ikev2') {
      _validateTunnelOptions(
        options,
        const {
          'auth',
          'auth-method',
          'method',
          'psk',
          'preshared-key',
          'pre-shared-key',
          'preSharedKey',
          'shared-secret',
          'secret',
          'username',
          'user',
          'eap-username',
          'password',
          'eap-password',
          'client-cert',
          'client-certificate',
          'certificate',
          'cert',
          'client-key',
          'private-key',
          'privateKey',
          'key',
          'ca-cert',
          'ca',
          'server-ca',
          'server-cert',
          'root-ca',
          'ca-certificate',
          'server-id',
          'remote-id',
          'remote-identity',
          'local-id',
          'local-identity',
          'identity',
          'local-address',
          'localAddress',
          'ip',
          'ipv6',
          'inner-address',
          'mtu',
          'nat-t',
          'request-internal-ip',
        },
        bools: const {'nat-t', 'request-internal-ip'},
        numbers: const {'mtu'},
      );
      final method =
          (options['auth'] ?? options['auth-method'] ?? options['method'])
              ?.toString()
              .trim()
              .toLowerCase();
      final hasPsk = const {
        'psk',
        'preshared-key',
        'pre-shared-key',
        'preSharedKey',
        'shared-secret',
        'secret',
      }.any(options.containsKey);
      final hasEapCredentials =
          (options['username'] ?? options['user'] ?? options['eap-username']) !=
              null &&
          (options['password'] ?? options['eap-password']) != null;
      final hasCertificate = const {
        'client-cert',
        'client-certificate',
        'certificate',
        'cert',
      }.any(options.containsKey);
      final hasClientKey = const {
        'client-key',
        'private-key',
        'privateKey',
        'key',
      }.any(options.containsKey);
      final hasCa = const {
        'ca-cert',
        'ca',
        'server-ca',
        'server-cert',
        'root-ca',
        'ca-certificate',
      }.any(options.containsKey);
      switch (method) {
        case null:
        case '':
          if (hasCertificate || hasClientKey) {
            if (!hasCertificate || !hasClientKey || !hasCa) return false;
          } else if (hasEapCredentials) {
            if (!hasCa) return false;
          } else if (!hasPsk) {
            return false;
          }
        case 'psk':
        case 'shared-key':
        case 'shared':
          if (!hasPsk) return false;
        case 'cert':
        case 'certificate':
        case 'x509':
          if (!hasCertificate || !hasClientKey || !hasCa) return false;
        case 'eap':
        case 'eap-mschapv2':
        case 'mschapv2':
        case 'eap_mschapv2':
          if (!hasEapCredentials || !hasCa) return false;
        default:
          invalid();
      }
      final mtu = options['mtu'];
      if (mtu != null && (mtu is! int || mtu < 576 || mtu > 65535)) {
        invalid();
      }
      for (final key in _ikev2AddressFields) {
        final value = options[key];
        if (value is String &&
            InternetAddress.tryParse(value.split('/').first) == null) {
          invalid();
        }
      }
      return true;
    }
    if (type == 'sstp') {
      _validateTunnelOptions(
        options,
        const {
          'username',
          'user',
          'password',
          'auth',
          'auth-method',
          'method',
          'ca-cert',
          'ca',
          'server-ca',
          'server-cert',
          'root-ca',
          'ca-certificate',
          'skip-cert-verify',
          'sni',
          'server-name',
          'servername',
          'local-address',
          'localAddress',
          'ip',
          'mtu',
        },
        bools: const {'skip-cert-verify'},
        numbers: const {'mtu'},
      );
      if ((options['username'] ?? options['user']) is! String ||
          options['password'] is! String) {
        return false;
      }
      final method =
          (options['auth'] ?? options['auth-method'] ?? options['method'])
              ?.toString()
              .trim()
              .toLowerCase();
      if (method != null &&
          !const {
            'mschapv2',
            'ms-chap-v2',
            'mschap',
            'chap',
            'ms-chapv2',
            'pap',
            'eap',
            'eap-mschapv2',
            'eap_mschapv2',
          }.contains(method)) {
        invalid();
      }
      if (options['skip-cert-verify'] == true) invalid();
      final mtu = options['mtu'];
      if (mtu != null && (mtu is! int || mtu < 576 || mtu > 65472)) {
        invalid();
      }
      for (final key in ['local-address', 'localAddress', 'ip']) {
        final value = options[key];
        if (value is String &&
            InternetAddress.tryParse(value.split('/').first) == null) {
          invalid();
        }
      }
      return true;
    }
    if (type == 'tailscale') {
      for (final (alias, canonical) in const [
        ('advertiseExitNode', 'advertise-exit-node'),
        ('pre-shared-key', 'preshared-key'),
        ('publicKey', 'peer-public-key'),
      ]) {
        if (options.containsKey(alias)) {
          if (options.containsKey(canonical)) invalid();
          options[canonical] = options.remove(alias);
        }
      }
      _validateTunnelOptions(
        options,
        const {
          'auth-key',
          'authKey',
          'authkey',
          'preauth-key',
          'preAuthKey',
          'control-url',
          'controlUrl',
          'control-server',
          'server-url',
          'serverUrl',
          'login-server',
          'hostname',
          'state',
          'state-file',
          'stateFile',
          'private-key',
          'privateKey',
          'machine-key',
          'machineKey',
          'node-key',
          'nodeKey',
          'control-key',
          'controlKey',
          'server-public-key',
          'serverPublicKey',
          'peer-public-key',
          'peerPublicKey',
          'public-key',
          'static-peer',
          'endpoint',
          'preshared-key',
          'presharedKey',
          'local-address',
          'localAddress',
          'ip',
          'ipv6',
          'mtu',
          'advertise-exit-node',
          'ca-cert',
          'ca',
          'server-ca',
          'server-cert',
          'root-ca',
          'control-ca',
          'ca-certificate',
        },
        bools: const {'advertise-exit-node'},
        numbers: const {'mtu'},
      );
      final hasControl = [
        'control-url',
        'controlUrl',
        'control-server',
        'server-url',
        'serverUrl',
        'login-server',
        'auth-key',
        'authKey',
        'authkey',
        'preauth-key',
        'preAuthKey',
      ].any(options.containsKey);
      final hasStaticPeer = [
        'peer-public-key',
        'peerPublicKey',
        'public-key',
        'static-peer',
      ].any(options.containsKey);
      if (hasStaticPeer && !hasControl) {
        final privateKey =
            options['private-key'] ??
            options['privateKey'] ??
            options['node-key'] ??
            options['nodeKey'];
        if (privateKey is! String || privateKey.isEmpty) return false;
        if (options['endpoint'] == null &&
            options['static-peer'] == null &&
            (server is! String || server.trim().isEmpty || port == null)) {
          return false;
        }
      }
      return hasControl ||
          hasStaticPeer ||
          (server is String &&
              server.trim().isNotEmpty &&
              !_hasControlByte(server));
    }
    if (type == 'easytier') {
      _validateTunnelOptions(
        options,
        const {
          'network-name',
          'networkName',
          'network-secret',
          'networkSecret',
          'secret',
          'credential',
          'peer-id',
          'peerId',
          'hostname',
          'instance-name',
          'local-address',
          'localAddress',
          'ip',
          'ipv4',
          'ipv6',
          'mtu',
          'protocol',
          'peer',
          'server-url',
          'control-url',
          'public-server',
          'relay-server',
          'static-peer',
          'secure-mode',
          'secureMode',
        },
        bools: const {'secure-mode', 'secureMode'},
        numbers: const {'mtu'},
        numberOrText: const {'peer-id', 'peerId'},
      );
      if (options['secure-mode'] == true || options['secureMode'] == true) {
        final secret =
            options['network-secret'] ??
            options['networkSecret'] ??
            options['secret'] ??
            options['credential'];
        if (secret is! String || secret.isEmpty) return false;
      }
      final peerId = options['peer-id'] ?? options['peerId'];
      if (peerId != null) {
        final value = peerId is int
            ? peerId
            : int.tryParse(peerId is String ? peerId.trim() : '');
        if (value == null || value < 1 || value > 0xffffffff) invalid();
      }
      final mtu = options['mtu'];
      if (mtu != null && (mtu is! int || mtu < 576 || mtu > 1900)) {
        invalid();
      }
      final protocol = options['protocol'];
      if (protocol != null &&
          (protocol is! String || protocol.trim().toLowerCase() != 'tcp')) {
        invalid();
      }
      for (final key in [
        'local-address',
        'localAddress',
        'ip',
        'ipv4',
        'ipv6',
      ]) {
        final value = options[key];
        if (value is String &&
            InternetAddress.tryParse(value.split('/').first) == null) {
          invalid();
        }
      }
      return true;
    }
    if (type == 'shadowtls') {
      // ShadowTLS needs a downstream protocol after its handshake, so the
      // standalone node cannot answer an HTTP latency probe.
      final password = options['password'];
      final sni =
          options['sni'] ?? options['server-name'] ?? options['tls-host'];
      final version = options['version'];
      if (version != null && version != 3 && version != '3') invalid();
      if (version != null) options['version'] = '3';
      if (options.containsKey('udp') && options.remove('udp') != false) {
        invalid();
      }
      final alpn = options['alpn'];
      if (alpn is List) {
        if (alpn.isEmpty ||
            alpn.any(
              (value) =>
                  value is! String ||
                  value.isEmpty ||
                  value.contains(',') ||
                  _hasControlByte(value),
            )) {
          invalid();
        }
        options['alpn'] = alpn.join(',');
      }
      return password is String &&
          password.isNotEmpty &&
          !_hasControlByte(password) &&
          sni is String &&
          sni.trim().isNotEmpty &&
          !_hasControlByte(sni);
    }
    if (type == 'tuic' || type == 'hysteria2') {
      final alpn = options['alpn'];
      if (options.containsKey('alpn') &&
          (alpn is! List ||
              alpn.isEmpty ||
              alpn.any(
                (p) =>
                    p is! String ||
                    p.trim().isEmpty ||
                    _hasControlByte(p) ||
                    utf8.encode(p).length > 255,
              ) ||
              alpn.cast<String>().fold<int>(
                    0,
                    (n, p) => n + utf8.encode(p).length + 1,
                  ) >
                  16384 ||
              (type == 'hysteria2' &&
                  (alpn.length != 1 || alpn.single != 'h3')))) {
        invalid();
      }
      if (options.containsKey('skip-cert-verify') &&
          options['skip-cert-verify'] is! bool) {
        invalid();
      }
    }
    switch (type) {
      case 'tuic':
        alias('congestion-controller', ['congestion_control']);
        alias('reduce-rtt', ['zero-rtt-handshake']);
        checkKeys(
          {
            'version',
            'token',
            'uuid',
            'password',
            'sni',
            'alpn',
            'disable-sni',
            'skip-cert-verify',
            'udp-relay-mode',
            'congestion-controller',
            'reduce-rtt',
            'heartbeat-interval',
          },
          nonText: {
            'version',
            'alpn',
            'disable-sni',
            'skip-cert-verify',
            'reduce-rtt',
            'heartbeat-interval',
          },
        );
        final interval = options['heartbeat-interval'];
        final hasToken = options.containsKey('token');
        final hasUuid = options.containsKey('uuid');
        final hasPassword = options.containsKey('password');
        final version = options.containsKey('version')
            ? options['version']
            : (hasToken ? 4 : 5);
        final hasMatchingIdentity = switch (version) {
          4 => hasToken && !hasUuid && !hasPassword,
          5 => !hasToken && hasUuid && hasPassword,
          _ => false,
        };
        if (version is! int ||
            !hasMatchingIdentity ||
            (options.containsKey('disable-sni') &&
                options['disable-sni'] is! bool) ||
            (options.containsKey('reduce-rtt') &&
                options['reduce-rtt'] != false) ||
            !const {
              null,
              'native',
              'quic',
            }.contains((options['udp-relay-mode'] as String?)?.toLowerCase()) ||
            !const {null, 'new-reno', 'new_reno', 'newreno'}.contains(
              (options['congestion-controller'] as String?)?.toLowerCase(),
            ) ||
            (options.containsKey('heartbeat-interval') &&
                (interval is! int || interval < 100 || interval > 86400000))) {
          invalid();
        }
      case 'hysteria2':
        alias('password', ['auth']);
        checkKeys(
          {
            'password',
            'sni',
            'alpn',
            'skip-cert-verify',
            'up',
            'down',
            'obfs',
            'obfs-password',
            'disable-mtu-discovery',
          },
          nonText: {
            'alpn',
            'skip-cert-verify',
            'up',
            'down',
            'disable-mtu-discovery',
          },
        );
        for (final key in ['up', 'down']) {
          final value = options[key];
          if (options.containsKey(key) &&
              (value is! int || value < 0 || value > 0xffffffff)) {
            invalid();
          }
        }
        if (!options.containsKey('password') ||
            (options.containsKey('disable-mtu-discovery') &&
                options['disable-mtu-discovery'] != false) ||
            (options.containsKey('obfs') !=
                options.containsKey('obfs-password')) ||
            (options.containsKey('obfs') &&
                ((options['obfs'] as String).toLowerCase() != 'salamander' ||
                    utf8.encode(options['obfs-password'] as String).length <
                        4))) {
          invalid();
        }
      case 'connect-ip':
      case 'masque':
        checkKeys({'sni', 'username', 'password', 'alpn'}, nonText: {'alpn'});
        final alpn = options['alpn'];
        if (options.containsKey('alpn') &&
            (alpn is! List ||
                alpn.length != 1 ||
                (type == 'connect-ip' && alpn.single == 'h3') ||
                !const {'h3', 'h2', 'http/1.1'}.contains(alpn.single))) {
          invalid();
        }
        final user = options['username'] as String?;
        final password = options['password'] as String?;
        final identity = options['sni'] ?? server;
        if (identity is! String ||
            identity.length > 253 ||
            InternetAddress.tryParse(identity) != null ||
            identity
                .replaceFirst(RegExp(r'\.$'), '')
                .split('.')
                .any(
                  (s) =>
                      s.isEmpty ||
                      s.length > 63 ||
                      s.startsWith('-') ||
                      s.endsWith('-') ||
                      !RegExp(r'^[A-Za-z0-9-]+$').hasMatch(s),
                ) ||
            (user == null) != (password == null) ||
            (user != null &&
                (user.contains(':') ||
                    utf8.encode('$user$password').length > 4096))) {
          invalid();
        }
      case 'snell':
        alias('psk', ['password']);
        final userKey =
            options.containsKey('user-key') || options.containsKey('userkey');
        alias('client-id', ['client_id', 'user-id', 'user-key', 'userkey']);
        checkKeys(
          {
            'psk',
            'version',
            'client-id',
            'obfs',
            'obfs-host',
            'obfs-uri',
            'reuse',
            'mode',
            'udp',
          },
          nonText: {'version', 'reuse', 'udp'},
        );
        if (!options.containsKey('psk')) return false;
        final version = options['version'] ?? 4;
        if (version is! int ||
            version < 3 ||
            version > 6 ||
            (options.containsKey('udp') && options['udp'] is! bool) ||
            (options.containsKey('mode') &&
                (version != 6 ||
                    !const {
                      'default',
                      'unshaped',
                    }.contains(options['mode']))) ||
            (version == 6 && options.containsKey('obfs')) ||
            (version == 3 && options.containsKey('client-id')) ||
            (version != 6 && userKey) ||
            (options.containsKey('reuse') && options['reuse'] != false) ||
            !const {null, 'http', 'tls'}.contains(options['obfs']) ||
            (options.containsKey('obfs-host') && options['obfs'] == null) ||
            (options.containsKey('obfs-uri') && options['obfs'] != 'http') ||
            utf8.encode(options['client-id'] as String? ?? '').length > 255) {
          invalid();
        }
      case 'shadowsocksr':
        alias('cipher', ['method']);
        alias('protocol-param', ['protocol_param']);
        alias('obfs-host', ['obfs_host', 'obfs-param']);
        checkKeys({
          'password',
          'cipher',
          'protocol',
          'protocol-param',
          'obfs',
          'obfs-host',
        });
        if (!options.containsKey('password')) return false;
        if (!const {
              'rc4',
              'rc4-md5',
              'aes-128-cfb',
              'aes-192-cfb',
              'aes-256-cfb',
              'aes-128-ctr',
              'aes-192-ctr',
              'aes-256-ctr',
              'chacha20',
              'chacha20-ietf',
              'salsa20',
            }.contains(options['cipher']) ||
            !const {
              null,
              'origin',
              'auth_sha1_v4',
              'auth_sha1_v4_compatible',
              'auth_aes128_md5',
              'auth_aes128_sha1',
            }.contains(options['protocol']) ||
            !const {
              null,
              'plain',
              'http_simple',
              'http_post',
              'tls1.2_ticket_auth',
              'tls1.2_ticket_fastauth',
            }.contains(options['obfs']) ||
            (options['obfs-host'] as String? ?? '').contains('#')) {
          invalid();
        }
      case 'hysteria':
        alias('auth-str', ['password', 'auth']);
        alias('up', ['up-mbps']);
        alias('down', ['down-mbps']);
        final alpn = options['alpn'];
        if (alpn is List && alpn.length == 1) options['alpn'] = alpn.single;
        checkKeys(
          {
            'auth-str',
            'up',
            'down',
            'sni',
            'alpn',
            'obfs',
            'skip-cert-verify',
            'disable-mtu-discovery',
          },
          nonText: {'up', 'down', 'skip-cert-verify', 'disable-mtu-discovery'},
        );
        if (!options.containsKey('auth-str')) return false;
        for (final key in ['up', 'down']) {
          final value = options[key];
          if (options.containsKey(key) &&
              (value is! int || value <= 0 || value > 0xffffffff)) {
            invalid();
          }
        }
        if (utf8.encode(options['auth-str'] as String).length > 65535 ||
            utf8.encode(options['alpn'] as String? ?? '').length > 255 ||
            (options.containsKey('skip-cert-verify') &&
                options['skip-cert-verify'] != false) ||
            (options.containsKey('disable-mtu-discovery') &&
                options['disable-mtu-discovery'] != false) ||
            const {
              'faketcp',
              'wechat',
            }.contains((options['obfs'] as String?)?.toLowerCase())) {
          invalid();
        }
    }
    return true;
  }

  static void _validateTunnelOptions(
    Map<String, dynamic> options,
    Set<String> fields, {
    Set<String> bools = const {},
    Set<String> numbers = const {},
    Set<String> numberOrText = const {},
  }) {
    for (final entry in options.entries) {
      if (!fields.contains(entry.key)) {
        throw FormatException(
          'Invalid or unsupported tunnel option "${entry.key}"',
        );
      }
      final value = entry.value;
      if (bools.contains(entry.key)) {
        if (value is! bool) {
          throw FormatException('Tunnel option "${entry.key}" must be boolean');
        }
      } else if (numbers.contains(entry.key)) {
        if (value is! int || value < 0) {
          throw FormatException(
            'Tunnel option "${entry.key}" must be a non-negative integer',
          );
        }
      } else if (numberOrText.contains(entry.key)) {
        if (value is! String && value is! int) {
          throw FormatException(
            'Tunnel option "${entry.key}" must be text or an integer',
          );
        }
      } else if (value is! String ||
          value.isEmpty ||
          _hasControlByte(
            _certificateFields.contains(entry.key) &&
                    value.startsWith('-----BEGIN ')
                ? value.replaceAll(RegExp(r'[\r\n]'), '')
                : value,
          )) {
        throw FormatException(
          'Tunnel option "${entry.key}" must be non-empty text',
        );
      }
    }
  }

  static const _certificateFields = {
    'client-cert',
    'client-certificate',
    'certificate',
    'cert',
    'client-key',
    'private-key',
    'privateKey',
    'key',
    'ca-cert',
    'ca',
    'server-ca',
    'server-cert',
    'root-ca',
    'control-ca',
    'ca-certificate',
  };

  static const _ikev2AddressFields = [
    'local-address',
    'localAddress',
    'ip',
    'ipv6',
    'inner-address',
  ];

  static bool _hasValidEndpoint(
    String type,
    Object? server,
    int? port,
    Map<String, dynamic> options,
  ) {
    final hasServer =
        server is String &&
        server.trim().isNotEmpty &&
        !_hasControlByte(server);
    if (port != null && (port < 1 || port > 65535)) return false;
    if (hasServer && port != null) return true;
    if (type == 'easytier') {
      return hasServer ||
          const {
            'peer',
            'static-peer',
            'server-url',
            'control-url',
            'public-server',
            'relay-server',
          }.any(options.containsKey);
    }
    if (type == 'tailscale') {
      return hasServer ||
          const {
            'control-url',
            'controlUrl',
            'control-server',
            'server-url',
            'serverUrl',
            'login-server',
            'auth-key',
            'authKey',
            'authkey',
            'preauth-key',
            'preAuthKey',
            'endpoint',
            'static-peer',
          }.any(options.containsKey);
    }
    return false;
  }

  /// Map subscription spellings onto Corduit's outbound types.
  static const Map<String, String> proxyTypeMapping = {
    'ss': 'shadowsocks',
    'shadowsocks': 'shadowsocks',
    'vmess': 'vmess',
    'vless': 'vless',
    'trojan': 'trojan',
    'hysteria2': 'hysteria2',
    'hy2': 'hysteria2',
    'tuic': 'tuic',
    'wireguard': 'wireguard',
    'http': 'http',
    'naive': 'naive',
    'naiveproxy': 'naive',
    'naive-proxy': 'naive',
    'naive+https': 'naive',
    'masque': 'masque',
    'connect-udp': 'masque',
    'connect-ip': 'connect-ip',
    'snell': 'snell',
    'ssr': 'shadowsocksr',
    'shadowsocksr': 'shadowsocksr',
    'hysteria': 'hysteria',
    'hy1': 'hysteria',
    'hysteria1': 'hysteria',
    'socks4': 'socks4',
    'socks4a': 'socks4',
    'socks4-a': 'socks4',
    'socks5': 'socks5',
    'socks': 'socks5',
    'ikev2': 'ikev2',
    'ike': 'ikev2',
    'ipsec': 'ikev2',
    'ipsec-ikev2': 'ikev2',
    'sstp': 'sstp',
    'anytls': 'anytls',
    'gost': 'gost-relay',
    'gost-relay': 'gost-relay',
    'ssh': 'ssh',
    'mieru': 'mieru',
    'openvpn': 'openvpn',
    'shadowquic': 'shadowquic',
    'tailscale': 'tailscale',
    'ts': 'tailscale',
    'easytier': 'easytier',
    'et': 'easytier',
    'shadowtls': 'shadowtls',
    'shadow-tls': 'shadowtls',
  };

  /// How each outbound type is written for people.
  static const Map<String, String> _outboundDisplayNames = {
    'shadowsocks': 'Shadowsocks',
    'vmess': 'VMess',
    'vless': 'VLESS',
    'trojan': 'Trojan',
    'hysteria2': 'Hysteria2',
    'tuic': 'TUIC',
    'http': 'HTTP / HTTPS',
    'socks5': 'SOCKS5',
  };

  /// Baseline capabilities before the running core version is available.
  static List<String> get supportedProtocols =>
      _outboundDisplayNames.values.toList();

  static List<String> protocolsFor(String version) => [
    ...supportedProtocols,
    if (supportsCorduit048(version)) ...[
      'WireGuard',
      'SOCKS4/4a',
      'NaiveProxy (h2)',
      'MASQUE (CONNECT-UDP)',
      'MASQUE (CONNECT-IP)',
      if (!_supportsCorduit(version, 9)) 'Snell 4/5 (TCP)',
      'ShadowsocksR (TCP)',
      'Hysteria 1 (TCP)',
      'TCP relay',
      'IKEv2',
      'SSTP',
      'Tailscale',
      'EasyTier',
      'ShadowTLS v3 (TCP)',
    ],
    if (_supportsCorduit(version, 9)) ...[
      'VLESS Vision / XUDP',
      'Snell 3–6',
      'AnyTLS',
      'GOST Relay',
      'Mieru',
      'SSH',
      'OpenVPN',
      'ShadowQUIC',
    ],
  ];

  /// Maps a Clash proxy type onto a corduit outbound type.
  ///
  /// An unknown spelling is excluded. Strict conversion checks references
  /// before the resulting profile can be activated.
  static String? _mapProxyType(String clashType) => proxyTypeMapping[clashType];

  // CONNECT-IP learns its address from the proxy. WireGuard and IKEv2
  // use a configured inner address to check the second hop's family.
  static bool _ipTunnelAcceptsHop(String? host, {String? localAddress}) {
    if (host == null || host.contains('%')) return false;
    final remote = InternetAddress.tryParse(host);
    if (remote == null || remote.isLoopback || remote.isMulticast) return false;
    final bytes = remote.rawAddress;
    if (bytes.every((b) => b == 0) ||
        (bytes.length == 4 && bytes.every((b) => b == 255))) {
      return false;
    }
    if (localAddress == null) {
      if (remote.isLinkLocal) return false;
      if (bytes.length == 4) return bytes.first != 0;
      return !(bytes[10] == 255 &&
          bytes[11] == 255 &&
          bytes.take(10).every((b) => b == 0));
    }
    final local = InternetAddress.tryParse(localAddress.split('/').first);
    return local != null && remote.type == local.type && remote != local;
  }

  /// The SIP003 plugins the engine builds, as profiles spell them.
  ///
  /// The list mirrors `corduit`'s `sip003::Plugin::parse`: `obfs` covers
  /// simple-obfs under all three of its names, `v2ray-plugin` is implemented
  /// in its websocket mode, and `shadow-tls` in version 3. A plugin outside
  /// this list fails the whole profile at engine start, so the converter
  /// screens it here, where one node can be dropped with its reason while
  /// the rest of the profile stays usable.
  static const Set<String> _shadowsocksPlugins = {
    'obfs',
    'simple-obfs',
    'obfs-local',
    'v2ray-plugin',
    'shadow-tls',
  };

  /// The Shadowsocks ciphers the engine builds: the 2017 AEAD suite, in both
  /// its plain and its `aead_` spelling. The engine folds the name's case
  /// before matching, so this set is compared lowercase too.
  static const Set<String> _shadowsocksCiphers = {
    'aes-256-gcm',
    'aead_aes_256_gcm',
    'aes-128-gcm',
    'aead_aes_128_gcm',
    'chacha20-ietf-poly1305',
    'aead_chacha20_poly1305',
  };

  /// The `load-balance` strategies the engine implements, spelled the way both
  /// Mihomo and corduit spell them. A strategy outside this set rotates
  /// round-robin there, so forwarding it verbatim would only hide the typo.
  static const Set<String> _loadBalanceStrategies = {
    'round-robin',
    'consistent-hashing',
    'sticky-sessions',
    'smart',
  };

  /// The modes a `PROXY-MODE` guard may name, in the engine's spelling.
  static const Set<String> _proxyModes = {'rule', 'global', 'direct'};

  /// Forwards a probe option the engine reads as an unsigned integer.
  ///
  /// The value is passed through only when the profile wrote an integer: a
  /// string or a float would be discarded by the engine anyway, and the one
  /// useful thing left to do is say so. A silently ignored `tolerance: "150"`
  /// is a probe policy the operator believes is in effect.
  static void _forwardIntegerOption(
    String name,
    Map<String, dynamic> group,
    Map<String, dynamic> options,
    String key,
    void Function(String message)? onWarning,
  ) {
    final value = group[key];
    if (value == null) return;
    if (value is int && value >= 0) {
      options[key] = value;
      return;
    }
    onWarning?.call(
      'Proxy group "$name" has a non-integer "$key" ($value); corduit ignores '
      'it and the built-in default applies.',
    );
  }

  // SIP003 plugins establish their own connection and cannot reuse a hop.
  static bool _shadowsocksHop(Map options) {
    const fields = {'cipher', 'method', 'password', 'udp'};
    final password = options['password'];
    if (!options.keys.every(fields.contains) ||
        password is! String ||
        password.isEmpty ||
        (options.containsKey('udp') && options['udp'] is! bool) ||
        (options.containsKey('cipher') && options.containsKey('method'))) {
      return false;
    }
    if (!options.containsKey('cipher') && !options.containsKey('method')) {
      return true;
    }
    final cipher = options['cipher'] ?? options['method'];
    return cipher is String &&
        _shadowsocksCiphers.contains(cipher.toLowerCase());
  }

  /// Why the engine cannot build [cipher], or `null` when it can.
  ///
  /// A missing cipher is fine — the engine defaults it to `aes-256-gcm` — and
  /// profiles occasionally spell the field `method`, which is why the caller
  /// hands over both keys.
  static String? _shadowsocksCipherProblem(Object? cipher) {
    final value = cipher?.toString().trim().toLowerCase() ?? '';
    if (value.isEmpty || _shadowsocksCiphers.contains(value)) {
      return null;
    }
    if (value.startsWith('2022-blake3-')) {
      return 'uses the Shadowsocks 2022 cipher "$value", which this engine '
          'does not implement (SIP022 framing is a different wire protocol); '
          'it builds the 2017 AEAD suite only.';
    }
    return 'names the Shadowsocks cipher "$value", which this engine cannot '
        'build (supported: aes-256-gcm, aes-128-gcm, chacha20-ietf-poly1305).';
  }

  /// Why the engine cannot wrap this node's plugin, or `null` when it can.
  ///
  /// Mirrors the option refusals in `corduit`'s `sip003::Plugin::parse`:
  /// a plugin mode, version or credential the engine cannot speak fails the
  /// whole profile at outbound construction, so such a node is dropped here
  /// instead, where the rest of the profile survives.
  static String? _shadowsocksPluginProblem(
    String plugin,
    Map<String, dynamic> proxyMap,
  ) {
    final rawOpts = proxyMap['plugin-opts'];
    final opts = rawOpts is Map ? rawOpts : const <String, dynamic>{};
    String opt(String key) => opts[key]?.toString().trim() ?? '';

    switch (plugin) {
      case 'v2ray-plugin':
        final mode = opt('mode').toLowerCase();
        if (mode.isNotEmpty && mode != 'websocket') {
          return 'requests v2ray-plugin mode "$mode", and this engine speaks '
              'its websocket mode only.';
        }
        if (_pluginFlag(opts['v2ray-http-upgrade'])) {
          return 'requests v2ray-plugin `v2ray-http-upgrade`, which this '
              'engine does not implement.';
        }
        final path = opt('path');
        if (path.isNotEmpty &&
            (!path.startsWith('/') || _hasControlByte(path))) {
          return 'names the v2ray-plugin path "$path", which cannot travel in '
              'a WebSocket request line.';
        }
        return null;
      case 'obfs':
      case 'simple-obfs':
      case 'obfs-local':
        final mode = opt('mode').toLowerCase();
        if (mode.isNotEmpty && mode != 'http' && mode != 'tls') {
          return 'requests simple-obfs mode "$mode", and this engine '
              'implements http and tls only.';
        }
        return null;
      case 'shadow-tls':
        final version = opt('version');
        if (version.isNotEmpty && version != '3') {
          return 'requests shadow-tls version "$version", and this engine '
              'speaks version 3 only.';
        }
        if (opt('host').isEmpty) {
          return 'requests shadow-tls without a `host`, which its handshake '
              'requires.';
        }
        if (opt('password').isEmpty) {
          return 'requests shadow-tls without a `password`, which its '
              'handshake requires.';
        }
        return null;
      default:
        return null;
    }
  }

  /// Whether [value] is one of the flag spellings the engine treats as true
  /// (`true`, `1`, `"true"`, `"1"`), mirroring `sip003`'s scalar handling.
  static bool _pluginFlag(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value?.toString().trim().toLowerCase() ?? '';
    return text == 'true' || text == '1';
  }

  /// Whether [text] holds a byte that cannot sit in an HTTP header line.
  static bool _hasControlByte(String text) =>
      text.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f);

  static ({
    List<Map<String, dynamic>> rules,
    Map<String, List<Map<String, dynamic>>> subRules,
    Map<String, String> scripts,
  })
  _extractRouting(
    Map<String, dynamic> clash, {
    required Set<String> availableOutbounds,
    required Set<String> availableRuleSets,
    required bool strict,
    void Function(String)? onWarning,
  }) {
    final wasm = _WasmBudget(clash);
    final tables = RuleCatalog.subRules(clash);
    final tableNames = tables.keys.toSet();
    List<Map<String, dynamic>> compile({List? table}) => _extractRules(
      clash,
      wasm: wasm,
      table: table,
      tableNames: tableNames,
      availableOutbounds: availableOutbounds,
      availableRuleSets: availableRuleSets,
      strict: strict || table != null,
      onWarning: onWarning,
    );
    final subRules = {
      for (final entry in tables.entries)
        entry.key: compile(table: entry.value),
    };
    final heights = <String, int?>{};
    int height(String name, int depth) {
      if (depth > RuleCatalog.maxDepth) {
        throw const FormatException('SUB-RULE nesting exceeds eight tables');
      }
      if (heights.containsKey(name)) {
        final cached = heights[name];
        if (cached == null) {
          throw const FormatException('Cyclic SUB-RULE tables');
        }
        return cached;
      }
      heights[name] = null;
      var longest = 1;
      for (final rule in subRules[name]!) {
        if (rule['rule_type'] != 'sub_rule') continue;
        final candidate = 1 + height(rule['outbound'] as String, depth + 1);
        if (candidate > longest) longest = candidate;
      }
      if (longest > RuleCatalog.maxDepth) {
        throw const FormatException('SUB-RULE nesting exceeds eight tables');
      }
      return heights[name] = longest;
    }

    for (final name in subRules.keys) {
      height(name, 1);
    }
    return (rules: compile(), subRules: subRules, scripts: wasm.scripts);
  }

  static List<Map<String, dynamic>> _extractRules(
    Map<String, dynamic> clash, {
    required _WasmBudget wasm,
    required List? table,
    required Set<String> tableNames,
    required Set<String> availableOutbounds,
    required Set<String> availableRuleSets,
    bool strict = false,
    void Function(String message)? onWarning,
  }) {
    final rules = <Map<String, dynamic>>[];
    final clashRules = table ?? clash['rules'] as List? ?? const [];
    String resolveTarget(String target, String source) {
      if (availableOutbounds.contains(target)) {
        return target;
      }
      if (strict) {
        throw FormatException(
          'Rule "$source" targets unavailable outbound "$target"',
        );
      }
      onWarning?.call(
        'Rule "$source" targets "$target", which the config does not '
        'declare; the rule falls back to DIRECT.',
      );
      return 'DIRECT';
    }

    final proxy = table == null
        ? _defaultRuleOutbound(clash, availableOutbounds)
        : '';
    final defaultSplit =
        table == null &&
        RuleCatalog.usesDefaultRouting(clash) &&
        proxy != 'DIRECT';
    final sets = clash['_defaultRuleSets'] as Map<String, String>;
    Iterable<String> learned(
      String name,
      String outbound, {
      bool cidr = false,
    }) sync* {
      if (availableRuleSets.contains(sets[name])) {
        yield 'RULE-SET,${sets[name]},$outbound${cidr ? ',no-resolve' : ''}';
      }
    }

    final routing = defaultSplit
        ? [
            ...clashRules,
            'DOMAIN-SUFFIX,localhost,DIRECT',
            'DOMAIN-SUFFIX,local,DIRECT',
            for (final host in RuleCatalog.proxySites)
              'DOMAIN-SUFFIX,$host,$proxy',
            for (final host in RuleCatalog.proxyHosts) 'DOMAIN,$host,$proxy',
            ...learned('private', 'DIRECT'),
            ...learned('reject', 'REJECT'),
            ...learned('proxy', proxy),
            ...learned('gfw', proxy),
            ...learned('direct', 'DIRECT'),
            'DOMAIN-SUFFIX,cn,DIRECT',
            if (availableRuleSets.contains(clash['_defaultCnProvider']))
              'RULE-SET,${clash['_defaultCnProvider']},DIRECT',
            'IP-CIDR,127.0.0.0/8,DIRECT,no-resolve',
            'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
            'IP-CIDR,172.16.0.0/12,DIRECT,no-resolve',
            'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve',
            'IP-CIDR,169.254.0.0/16,DIRECT,no-resolve',
            'IP-CIDR6,::1/128,DIRECT,no-resolve',
            'IP-CIDR6,fc00::/7,DIRECT,no-resolve',
            'IP-CIDR6,fe80::/10,DIRECT,no-resolve',
            ...learned('lancidr', 'DIRECT', cidr: true),
            ...learned('telegramcidr', proxy, cidr: true),
            // An unknown CDN hostname keeps the proxy even when its edge
            // IP geolocates to China. Bare IP connections still use GeoIP.
            'DOMAIN-REGEX,^[^:]+[.][A-Za-z][A-Za-z0-9-]*[.]?\$,$proxy',
            ...learned('cncidr', 'DIRECT', cidr: true),
            'GEOIP,CN,DIRECT,no-resolve',
          ]
        : clashRules;
    for (final rule in routing) {
      if (strict && rule is! String) {
        throw FormatException('Malformed routing rule: $rule');
      }
      if (rule is String) {
        final parts = RuleCatalog.splitFields(rule);
        if (strict && parts.length < 2) {
          throw FormatException('Malformed routing rule: $rule');
        }
        if (parts.length >= 2) {
          final ruleType = parts[0].trim();
          var payload = parts.length >= 3 ? parts[1].trim() : '';
          final outbound = parts.length >= 3
              ? parts[2].trim()
              : parts[1].trim();
          var mappedType = _mapRuleType(ruleType);
          wasm.check(mappedType, payload);

          if (mappedType == null) {
            if (strict) {
              throw FormatException('Unsupported routing rule: $rule');
            }
            onWarning?.call(
              'Rule "$rule" uses "$ruleType", which corduit has no rule type '
              'for; the rule was skipped.',
            );
            continue;
          }

          var noResolve = parts
              .skip(3)
              .any((flag) => flag.trim().toLowerCase() == 'no-resolve');
          if (strict) {
            if ((mappedType == 'match' && parts.length != 2) ||
                (mappedType != 'match' &&
                    (parts.length < 3 || payload.isEmpty)) ||
                outbound.isEmpty) {
              throw FormatException('Malformed routing rule: $rule');
            }
            final modifiers = _routingModifiers(mappedType, parts.skip(3));
            mappedType = modifiers.type;
            noResolve = modifiers.noResolve;
          }

          if (mappedType == 'geosite' && !availableRuleSets.contains(payload)) {
            onWarning?.call(
              'Rule "$rule" references the geosite category "$payload". '
              'Categories are routed from downloaded rule sets here, and none '
              'supplies that one; the rule was skipped.',
            );
            continue;
          }

          if (mappedType == 'rule_set' &&
              !availableRuleSets.contains(payload)) {
            onWarning?.call(
              'Rule "$rule" references the rule set "$payload", which is not '
              'available; the rule was skipped.',
            );
            continue;
          }

          if (mappedType == 'proxy_mode') {
            // The engine parses this payload against an exact vocabulary at
            // compile time, and matches it case-insensitively afterwards, so a
            // profile that wrote `Global` can be normalised instead of failing
            // the whole configuration.
            if (!_proxyModes.contains(payload.toLowerCase())) {
              if (strict) {
                throw FormatException(
                  'Rule "$rule" guards on mode "$payload", which the engine '
                  'does not have; expected rule, global or direct.',
                );
              }
              onWarning?.call(
                'Rule "$rule" guards on mode "$payload", which the engine does '
                'not have; the rule was skipped.',
              );
              continue;
            }
            payload = payload.toLowerCase();
          }

          if (mappedType == 'and' ||
              mappedType == 'or' ||
              mappedType == 'not' ||
              mappedType == 'sub_rule') {
            final subRule = mappedType == 'sub_rule';
            final children = _parseLogicalRule(
              subRule ? '($payload)' : payload,
              availableRuleSets: availableRuleSets,
              wasm: wasm,
            );
            if (subRule &&
                (parts.length != 3 ||
                    !tableNames.contains(outbound) ||
                    children?.length != 1)) {
              throw const FormatException(
                'SUB-RULE requires a single guard and a declared table',
              );
            }
            if (children == null) {
              if (strict) {
                throw FormatException('Invalid logical routing rule: $rule');
              }
              onWarning?.call(
                'Rule "$rule" has a condition this build cannot read; the '
                'rule was skipped.',
              );
              continue;
            }
            if (mappedType == 'not' && children.length != 1) {
              if (strict) {
                throw FormatException(
                  'NOT requires exactly one condition: $rule',
                );
              }
              onWarning?.call(
                'Rule "$rule" negates ${children.length} conditions; NOT '
                'takes exactly one, so the rule was skipped.',
              );
              continue;
            }
            final target = subRule ? outbound : resolveTarget(outbound, rule);
            rules.add({
              'rule_type': mappedType,
              'payload': '',
              'outbound': target,
              'process_name': null,
              'rules': _attachOutbound(children, target),
            });
            continue;
          }

          final target = resolveTarget(outbound, rule);
          // Corduit 0.4.5 accepts inbound predicates in nested RuleConfig
          // objects only. A one-child AND preserves their order and meaning.
          if (mappedType.startsWith('in_')) {
            rules.add({
              'rule_type': 'and',
              'payload': '',
              'outbound': target,
              'rules': [
                {'type': mappedType, 'payload': payload, 'outbound': target},
              ],
            });
            continue;
          }
          rules.add({
            'rule_type': mappedType,
            'payload': payload,
            'outbound': target,
            'process_name': null,
            if (noResolve) 'no_resolve': true,
          });
        }
      }
    }

    // Add final MATCH rule if not present
    if (table == null &&
        (rules.isEmpty || rules.last['rule_type'] != 'match')) {
      rules.add({
        'rule_type': 'match',
        'payload': '',
        'outbound': proxy,
        'process_name': null,
      });
    }

    return rules;
  }

  static String _defaultRuleOutbound(
    Map<String, dynamic> clash,
    Set<String> available,
  ) {
    final proxyGroups = clash['proxy-groups'] as List? ?? const [];
    for (final group in proxyGroups) {
      if (group is Map && group['name'] != null) {
        final name = group['name'].toString();
        if (available.contains(name)) {
          return name;
        }
      }
    }

    final proxies = clash['proxies'] as List? ?? const [];
    for (final proxy in proxies) {
      if (proxy is Map && proxy['name'] != null) {
        final name = proxy['name'].toString();
        if (available.contains(name)) {
          return name;
        }
      }
    }

    return proxies.isEmpty ? 'DIRECT' : 'REJECT';
  }

  /// Preserve supported modifiers; never silently reinterpret a runtime rule.
  static ({String type, bool noResolve}) _routingModifiers(
    String type,
    Iterable<String> fields,
  ) {
    var source = false;
    var noResolve = false;
    for (final field in fields) {
      switch (field.trim().toLowerCase()) {
        case 'src' when type == 'ip_cidr' && !source:
          source = true;
        case 'no-resolve'
            when const {'ip_cidr', 'geoip', 'rule_set'}.contains(type) &&
                !noResolve:
          noResolve = true;
        default:
          throw FormatException(
            'Unsupported or duplicate routing modifier "$field" for $type',
          );
      }
    }
    return (type: source ? 'src_ip_cidr' : type, noResolve: noResolve);
  }

  /// Converts a Clash logical condition into the engine's nested child rules.
  ///
  /// Returns `null` for a condition this build cannot express: a malformed
  /// bracket list, a sub-rule type the engine has no equivalent for, a
  /// sub-rule naming a rule set that is not available, or nesting past
  /// [RuleCatalog.maxDepth]. The caller skips the whole rule then — a logical rule
  /// that matches on part of its condition silently routes traffic the
  /// profile meant to protect.
  static List<Map<String, dynamic>>? _parseLogicalRule(
    String condition, {
    required Set<String> availableRuleSets,
    required _WasmBudget wasm,
  }) {
    final children = _parseConditionList(condition, availableRuleSets, 1, wasm);
    if (children == null || children.isEmpty) return null;
    return children;
  }

  /// Copies the rule's target onto every child. The engine reads the target
  /// from the rule that decides, but a child is a rule as far as the config
  /// format is concerned, so each one has to carry a valid one.
  static List<Map<String, dynamic>> _attachOutbound(
    List<Map<String, dynamic>> rules,
    String outbound,
  ) {
    return [
      for (final rule in rules)
        {
          ...rule,
          'outbound': outbound,
          if (rule['rules'] case final List<dynamic> nested)
            'rules': _attachOutbound(
              nested.cast<Map<String, dynamic>>(),
              outbound,
            ),
        },
    ];
  }

  static List<Map<String, dynamic>>? _parseConditionList(
    String condition,
    Set<String> availableRuleSets,
    int depth,
    _WasmBudget wasm,
  ) {
    if (depth > RuleCatalog.maxDepth) return null;
    final inner = RuleCatalog.stripOuterParens(condition.trim());
    if (inner == null) return null;

    final children = <Map<String, dynamic>>[];
    for (final part in RuleCatalog.splitFields(inner)) {
      final piece = part.trim();
      if (piece.isEmpty) return null;
      final body = RuleCatalog.stripOuterParens(piece);
      if (body == null) return null;
      final fields = RuleCatalog.splitFields(body);
      if (fields.length < 2) return null;
      var childType = _mapRuleType(fields[0].trim());
      if (childType == null ||
          childType == 'match' ||
          childType == 'sub_rule') {
        return null;
      }
      final isPort = const {
        'dst_port',
        'src_port',
        'in_port',
      }.contains(childType);
      var childPayload = isPort
          ? fields.sublist(1).join(',').trim()
          : fields[1].trim();
      var noResolve = false;
      try {
        final modifiers = _routingModifiers(
          childType,
          isPort ? const [] : fields.skip(2),
        );
        childType = modifiers.type;
        noResolve = modifiers.noResolve;
      } on FormatException {
        return null;
      }

      if (childType == 'and' || childType == 'or' || childType == 'not') {
        final nested = _parseConditionList(
          childPayload,
          availableRuleSets,
          depth + 1,
          wasm,
        );
        if (nested == null ||
            nested.isEmpty ||
            noResolve ||
            (childType == 'not' && nested.length != 1)) {
          return null;
        }
        children.add({
          'type': childType,
          'payload': '',
          'process_name': null,
          'rules': nested,
        });
        continue;
      }

      if (childPayload.isEmpty) return null;
      wasm.check(childType, childPayload);
      if ((childType == 'rule_set' || childType == 'geosite') &&
          !availableRuleSets.contains(childPayload)) {
        return null;
      }
      // A nested guard names a mode too, and one the engine does not have can
      // never fire: treat it like any other condition this build cannot read.
      // A recognised one is normalised to the spelling the engine parses.
      if (childType == 'proxy_mode') {
        if (!_proxyModes.contains(childPayload.toLowerCase())) return null;
        childPayload = childPayload.toLowerCase();
      }
      children.add({
        'type': childType,
        'payload': childPayload,
        'process_name': null,
        if (noResolve) 'no_resolve': true,
      });
    }
    return children;
  }

  /// Maps a Clash rule type onto a corduit rule type.
  ///
  /// `null` identifies a predicate the converter cannot send to Corduit.
  static String? _mapRuleType(String clashRuleType) {
    switch (clashRuleType.toUpperCase()) {
      case 'DOMAIN':
        return 'domain';
      case 'DOMAIN-SUFFIX':
        return 'domain_suffix';
      case 'DOMAIN-KEYWORD':
        return 'domain_keyword';
      case 'DOMAIN-REGEX':
        return 'domain_regex';
      case 'WASM':
        return 'wasm';
      case 'SCRIPT':
        return 'script';
      case 'SUB-RULE':
        return 'sub_rule';
      case 'GEOIP':
        return 'geoip';
      case 'IP-CIDR':
      case 'IP-CIDR6':
        return 'ip_cidr';
      case 'SRC-IP-CIDR':
        return 'src_ip_cidr';
      case 'PROCESS-NAME':
        return 'process_name';
      case 'PROCESS-PATH':
        return 'process_path';
      case 'PROCESS-NAME-REGEX':
        return 'process_name_regex';
      case 'PROCESS-PATH-REGEX':
        return 'process_path_regex';
      case 'NETWORK':
        return 'network';
      case 'MATCH':
      case 'FINAL':
        return 'match';
      case 'RULE-SET':
        return 'rule_set';
      case 'GEOSITE':
        return 'geosite';
      // corduit 0.4.0 gained the mode guard, which is the only way a dialect
      // that spells direct/global as rules can load at all. The payload is a
      // mode name, checked where the rule is built.
      case 'PROXY-MODE':
      case 'PROXY_MODE':
        return 'proxy_mode';
      case 'DST-PORT':
        return 'dst_port';
      case 'SRC-PORT':
        return 'src_port';
      case 'IN-PORT':
        return 'in_port';
      case 'IN-TYPE':
        return 'in_type';
      case 'IN-USER':
        return 'in_user';
      case 'IN-NAME':
        return 'in_name';
      case 'AND':
        return 'and';
      case 'OR':
        return 'or';
      case 'NOT':
        return 'not';
      default:
        return null;
    }
  }
}

// The engine validates instructions and the ABI. Count nested conditions
// against the same limits as the top-level routing table.
final class _WasmBudget {
  static final _hex = RegExp(r'^0061736[dD]01000000[0-9a-fA-F]+$');
  final scripts = <String, String>{};
  int _remaining = 4 << 20;
  int _count = 0;

  _WasmBudget(Map<String, dynamic> profile) {
    if (profile.containsKey('wasm-scripts') &&
        profile.containsKey('wasm_scripts')) {
      throw const FormatException('Duplicate WASM script declarations');
    }
    final source = profile['wasm-scripts'] ?? profile['wasm_scripts'];
    if (source == null) return;
    if (source is! Map) {
      throw const FormatException('wasm-scripts must be a mapping');
    }
    for (final MapEntry(:key, :value) in source.entries) {
      if (key is! String ||
          key.isEmpty ||
          key.trim() != key ||
          RegExp(r'[,()\x00-\x1f\x7f]').hasMatch(key) ||
          value is! String) {
        throw const FormatException('Invalid named WASM predicate');
      }
      _add(value);
      scripts[key] = value;
    }
  }

  void check(String? type, String payload) {
    if (type == 'wasm') _add(payload);
    if (type == 'script' && !scripts.containsKey(payload)) {
      throw const FormatException('Unknown named WASM predicate');
    }
  }

  void _add(String hex) {
    if (++_count > 64 ||
        hex.length > _remaining * 2 ||
        hex.length.isOdd ||
        !_hex.hasMatch(hex)) {
      throw const FormatException(
        'Expected hexadecimal WebAssembly v1 modules within the 64 module, 4 MiB routing limit',
      );
    }
    _remaining -= hex.length ~/ 2;
  }
}
