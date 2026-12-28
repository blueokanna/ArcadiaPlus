import 'dart:convert';

enum DashboardSection { connection, actions, traffic, exit, system }

enum DashboardDensity { comfortable, compact }

final class DashboardLayout {
  const DashboardLayout.defaults()
    : order = DashboardSection.values,
      hidden = const {},
      density = DashboardDensity.comfortable;

  DashboardLayout({
    required Iterable<DashboardSection> order,
    required Iterable<DashboardSection> hidden,
    required this.density,
  }) : order = List.unmodifiable({...order, ...DashboardSection.values}),
       hidden = Set.unmodifiable(
         hidden.where((section) => section != DashboardSection.connection),
       );

  final List<DashboardSection> order;
  final Set<DashboardSection> hidden;
  final DashboardDensity density;

  static DashboardLayout decode(Object? stored) {
    if (stored is! String) return const DashboardLayout.defaults();
    try {
      final data = jsonDecode(stored);
      if (data is Map) {
        return DashboardLayout(
          order: _sections(data['order']),
          hidden: _sections(data['hidden']),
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
    'order': order.map((section) => section.name).toList(),
    'hidden': hidden.map((section) => section.name).toList(),
    'density': density.name,
  });
}
