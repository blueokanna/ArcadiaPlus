/// Lower a static dialer dependency to Corduit's ordered TCP relay. The
/// original tag always denotes the entire route, including in GLOBAL. Only
/// generated relays may reference the internal tag of an individual exit.
final class DialerRoutes {
  DialerRoutes._(this.nodes, this.groups, this.publicNames);

  final List<Map<String, dynamic>> nodes;
  final List<dynamic> groups;
  final Map<String, String> publicNames;

  static const _keys = {'dialer-proxy', 'dialer_proxy', 'detour'};
  static const _invalid = FormatException(
    'Invalid or unsupported dialer route',
  );

  static DialerRoutes? resolve(List proxies, List groups) {
    bool hasDialer(Object? node) => node is Map && _keys.any(node.containsKey);
    if (groups.any(hasDialer)) throw _invalid;
    if (!proxies.any(hasDialer)) return null;
    final used = <String>{'DIRECT', 'REJECT', 'GLOBAL'};
    final hops = <String, String>{};
    final nodes = <Map<String, dynamic>>[];
    for (final node in proxies) {
      if (node is! Map<String, dynamic>) throw _invalid;
      final name = node['name'];
      if (name is! String || !used.add(name)) throw _invalid;
      if (!hasDialer(node)) {
        nodes.add(node);
        continue;
      }
      final fields = _keys.where(node.containsKey);
      if (fields.length != 1) throw _invalid;
      final copy = Map<String, dynamic>.of(node);
      final key = fields.single;
      final via = copy.remove(key);
      if (key == 'dialer-proxy' && via == '') {
        nodes.add(copy);
        continue;
      }
      if (via is! String || via.isEmpty || via.trim() != via) throw _invalid;
      if (via != 'DIRECT') {
        if (node['udp'] == true) throw _invalid;
        hops[name] = via;
      }
      nodes.add(copy);
    }
    // A missing member must not become valid by guessing an internal tag.
    for (final group in groups) {
      if (group is! Map || group['name'] is! String) throw _invalid;
      used.add(group['name'] as String);
      if (group['proxies'] case final List members) {
        used.addAll(members.whereType<String>());
      }
    }
    used.addAll(hops.values);
    final privateNames = <String, String>{};
    var next = 0;
    for (final copy in nodes) {
      final name = copy['name'] as String;
      if (!hops.containsKey(name)) continue;
      String tag;
      do {
        tag = '@arcadia-hop-${next++}';
      } while (!used.add(tag));
      privateNames[name] = tag;
      copy['name'] = tag;
    }
    final compiled = List<dynamic>.of(groups);
    for (final exit in hops.keys) {
      final chain = <String>[];
      var name = exit;
      while (true) {
        final tag = privateNames[name] ?? name;
        if (chain.length >= 8 || chain.contains(tag)) throw _invalid;
        chain.add(tag);
        final via = hops[name];
        if (via == null) break;
        name = via;
      }
      compiled.add(<String, dynamic>{
        'name': exit,
        'type': 'relay',
        'proxies': chain.reversed.toList(growable: false),
      });
    }
    return DialerRoutes._(nodes, compiled, {
      for (final e in privateNames.entries) e.value: e.key,
    });
  }
}
