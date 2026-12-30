import 'dart:convert';

enum DashboardSection { connection, actions, services, traffic, exit, speed }

enum DashboardDensity { comfortable, compact }

final class DashboardLayout {
  const DashboardLayout.defaults()
    : hidden = const {},
      density = DashboardDensity.comfortable;

  DashboardLayout({
    required Iterable<DashboardSection> hidden,
    required this.density,
  }) : hidden = Set.unmodifiable(
         hidden.where((section) => section != DashboardSection.connection),
       );

  List<DashboardSection> get order => DashboardSection.values;
  final Set<DashboardSection> hidden;
  final DashboardDensity density;

  /// Keep related panels on one row. A hidden companion frees the entire
  /// width, and the sliver only mounts rows close to the viewport.
  List<(DashboardSection, DashboardSection?)> rows({required bool wide}) {
    if (!wide) {
      return [
        for (final section in order)
          if (!hidden.contains(section)) (section, null),
      ];
    }
    const pairs = [
      (DashboardSection.connection, DashboardSection.traffic),
      (DashboardSection.actions, DashboardSection.services),
      (DashboardSection.exit, DashboardSection.speed),
    ];
    return [
      for (final (left, right) in pairs)
        if (!hidden.contains(left))
          (left, hidden.contains(right) ? null : right)
        else if (!hidden.contains(right))
          (right, null),
    ];
  }

  static DashboardLayout decode(Object? stored) {
    if (stored is! String) return const DashboardLayout.defaults();
    try {
      final data = jsonDecode(stored);
      if (data is Map) {
        final hidden = _sections(data['hidden']).toSet();
        // Older layouts hid the checks along with their enclosing actions card.
        if (data['version'] == null &&
            hidden.contains(DashboardSection.actions)) {
          hidden.add(DashboardSection.services);
        }
        return DashboardLayout(
          hidden: hidden,
          density: data['density'] == DashboardDensity.compact.name
              ? DashboardDensity.compact
              : DashboardDensity.comfortable,
        );
      }
    } on FormatException {
      return const DashboardLayout.defaults();
    }
    return const DashboardLayout.defaults();
  }

  static Iterable<DashboardSection> _sections(Object? values) sync* {
    if (values is! List) return;
    for (final value in values) {
      for (final section in DashboardSection.values) {
        if (value == section.name) yield section;
      }
    }
  }

  String encode() => jsonEncode({
    'version': 2,
    'hidden': hidden.map((section) => section.name).toList(),
    'density': density.name,
  });
}
