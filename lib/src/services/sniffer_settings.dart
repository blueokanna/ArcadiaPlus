/// A null setting inherits the subscription. Store overrides independently so
/// refreshing a subscription cannot copy its defaults into local preferences.
class SnifferSettings {
  static const protocols = ['HTTP', 'TLS', 'QUIC'];
  static const strategies = ['auto', 'on', 'off'];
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

  Map<String, dynamic>? apply(Object? subscription) {
    if (subscription == null && isEmpty) return null;
    if (subscription != null && subscription is! Map) {
      throw const FormatException('Expected a sniffer object');
    }
    final result = <String, dynamic>{
      if (subscription is Map) ...Map<String, dynamic>.from(subscription),
    };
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
