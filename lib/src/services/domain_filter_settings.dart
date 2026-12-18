import 'dart:io' show InternetAddress;

/// User rules shared by all profiles. A wildcard matches its apex and children.
final class DomainFilterSettings {
  const DomainFilterSettings.disabled() : enabled = false, patterns = const [];

  DomainFilterSettings({
    required this.enabled,
    required Iterable<String> patterns,
  }) : patterns = List.unmodifiable(patterns.map(normalize).toSet());

  final bool enabled;
  final List<String> patterns;

  bool get applies => enabled && patterns.isNotEmpty;

  static final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _numeric = RegExp(r'^[0-9]+$');

  static String normalize(String input) {
    var host = input.trim().toLowerCase();
    final suffix = host.startsWith('*.');
    if (suffix) host = host.substring(2);
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    final labels = host.split('.');
    if (host.length > 253 ||
        !labels.every(_label.hasMatch) ||
        _numeric.hasMatch(labels.last) ||
        InternetAddress.tryParse(host) != null) {
      throw const FormatException('Expected a hostname or *.suffix');
    }
    return suffix ? '*.$host' : host;
  }

  factory DomainFilterSettings.fromJson(Map<String, dynamic> json) =>
      DomainFilterSettings(
        enabled: json['enabled'] as bool? ?? false,
        patterns: (json['patterns'] as List? ?? const []).cast<String>(),
      );

  Map<String, dynamic> toJson() => {'enabled': enabled, 'patterns': patterns};

  DomainFilterSettings copyWith({bool? enabled, Iterable<String>? patterns}) =>
      DomainFilterSettings(
        enabled: enabled ?? this.enabled,
        patterns: patterns ?? this.patterns,
      );
}
