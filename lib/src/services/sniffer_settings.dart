/// A null setting inherits the subscription. Store overrides independently so
/// refreshing a subscription cannot copy its defaults into local preferences.
class SnifferSettings {
  static const protocols = ['HTTP', 'TLS', 'QUIC'];
  static const strategies = ['auto', 'on', 'off'];
  static final _hostLabel = RegExp(
    r'^[a-zA-Z0-9*?](?:[a-zA-Z0-9*?-]{0,61}[a-zA-Z0-9*?])?$',
  );
  static final _wildcards = RegExp(r'[*?]');
  static final _deviceName = RegExp(r'^[a-zA-Z0-9-]+(?: +[a-zA-Z0-9-]+)+$');
  final String? strategy;
  final bool? forceDnsMapping;
  final Map<String, String> ports;
  final Map<String, bool> overrideDestination;

  const SnifferSettings({
    this.strategy,
    this.forceDnsMapping,
    this.ports = const {},
    this.overrideDestination = const {},
  });

  bool get isEmpty =>
      strategy == null &&
      forceDnsMapping == null &&
      ports.isEmpty &&
      overrideDestination.isEmpty;

  Map<String, dynamic> toJson() => {
    if (strategy != null) 'strategy': strategy,
    if (forceDnsMapping != null) 'forceDnsMapping': forceDnsMapping,
    if (ports.isNotEmpty) 'ports': ports,
    if (overrideDestination.isNotEmpty)
      'overrideDestination': overrideDestination,
  };

  factory SnifferSettings.fromJson(Object? raw) {
    if (raw is! Map) return const SnifferSettings();
    final destination = raw['overrideDestination'];
    final ports = raw['ports'];
    final validPorts = <String, String>{};
    for (final key in protocols) {
      if (ports is Map && ports[key] is String) {
        final list = parsePorts(ports[key]);
        if (list != null && list.isNotEmpty) validPorts[key] = list.join(', ');
      }
    }
    return SnifferSettings(
      strategy: strategies.contains(raw['strategy']) ? raw['strategy'] : null,
      forceDnsMapping: raw['forceDnsMapping'] is bool
          ? raw['forceDnsMapping']
          : null,
      ports: Map.unmodifiable(validPorts),
      overrideDestination: Map.unmodifiable({
        for (final key in protocols)
          if (destination is Map && destination[key] is bool)
            key: destination[key] as bool,
      }),
    );
  }

  static List<String>? parsePorts(String value) {
    if (value.trim().isEmpty) return const [];
    if (value.length > 4096) return null;
    final parts = value.split(',');
    if (parts.length > 256) return null;
    final range = RegExp(r'^(\d{1,5})(?:\s*-\s*(\d{1,5}))?$');
    final result = <String>[];
    for (final part in parts) {
      final match = range.firstMatch(part.trim());
      if (match == null) return null;
      final first = int.parse(match[1]!);
      final last = int.parse(match[2] ?? match[1]!);
      if (first == 0 || first > last || last > 65535) return null;
      result.add(first == last ? '$first' : '$first-$last');
    }
    return result;
  }

  static void _normaliseDomains(
    Map<String, dynamic> settings,
    String field,
    void Function(String)? onWarning,
  ) {
    final alias = field.replaceAll('-', '_');
    if (!settings.containsKey(field) && !settings.containsKey(alias)) return;
    if (settings.containsKey(field) && settings.containsKey(alias)) {
      throw FormatException('Duplicate sniffer.$field');
    }
    final entries = settings.remove(alias) ?? settings[field];
    if (entries is! List || entries.length > 256) {
      throw FormatException('Expected up to 256 entries in sniffer.$field');
    }
    final patterns = <String>[];
    var deviceNames = 0;
    for (final (index, entry) in entries.indexed) {
      final pattern = entry is String ? entry.trim() : '';
      // Some Mihomo subscriptions exclude device names used as non-DNS SNI.
      // Corduit already discards those names when extracting a hostname.
      if (field == 'skip-domain' && _deviceName.hasMatch(pattern)) {
        deviceNames++;
        continue;
      }
      final prefixLength = pattern.startsWith('+.')
          ? 2
          : pattern.startsWith('.')
          ? 1
          : 0;
      final host = pattern
          .substring(prefixLength)
          .replaceFirst(RegExp(r'\.$'), '');
      final glob = prefixLength == 0 ? host : '*.$host';
      if (glob.length > 253 ||
          glob.contains('**') ||
          _wildcards.allMatches(glob).length > 16 ||
          !host.split('.').every(_hostLabel.hasMatch)) {
        throw FormatException(
          'Invalid hostname pattern in sniffer.$field[$index]',
        );
      }
      patterns.add(pattern);
    }
    settings[field] = patterns;
    if (deviceNames > 0) {
      onWarning?.call(
        'Ignored $deviceNames non-hostname device exclusions in sniffer.$field.',
      );
    }
  }

  Map<String, dynamic>? apply(
    Object? subscription, {
    void Function(String message)? onWarning,
  }) {
    if (subscription == null && isEmpty) return null;
    if (subscription != null && subscription is! Map) {
      throw const FormatException('Expected a sniffer object');
    }
    final result = <String, dynamic>{
      if (subscription is Map) ...Map<String, dynamic>.from(subscription),
    };
    for (final field in const ['skip-domain', 'force-domain']) {
      _normaliseDomains(result, field, onWarning);
    }
    if (strategy != null) {
      result.remove('enable');
      result['strategy'] = strategy;
    }
    if (forceDnsMapping != null) {
      result.remove('force_dns_mapping');
      result['force-dns-mapping'] = forceDnsMapping;
    }
    if (ports.isNotEmpty || overrideDestination.isNotEmpty) {
      final existing = result['sniff'];
      if (existing != null && existing is! Map) {
        throw const FormatException('Expected a sniffer.sniff object');
      }
      // A missing protocol table enables all defaults. An explicit table
      // enables only its own keys. Preserve that difference during a patch.
      final sniff = existing is Map
          ? Map<String, dynamic>.from(existing)
          : <String, dynamic>{
              for (final p in protocols) p: <String, dynamic>{},
            };
      for (final key in protocols) {
        if (!ports.containsKey(key) && !overrideDestination.containsKey(key)) {
          continue;
        }
        final lower = key.toLowerCase();
        if (sniff.containsKey(lower) && sniff.containsKey(key)) {
          throw FormatException('Duplicate sniffer protocol $key');
        }
        final item = sniff.remove(lower) ?? sniff[key];
        if (item != null && item is! Map) {
          throw FormatException('Invalid sniffer protocol $key');
        }
        final fields = item is Map
            ? Map<String, dynamic>.from(item)
            : <String, dynamic>{};
        if (ports[key] case final String value) {
          final list = parsePorts(value);
          if (list == null || list.isEmpty) {
            throw FormatException('Invalid $key ports');
          }
          fields['ports'] = list;
        }
        if (overrideDestination.containsKey(key)) {
          fields.remove('override_destination');
          fields['override-destination'] = overrideDestination[key];
        }
        sniff[key] = fields;
      }
      result['sniff'] = sniff;
    }
    return result;
  }
}
