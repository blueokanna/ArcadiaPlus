part of 'mihomo_groups.dart';

/// Declarative node edits, compiled once per provider. Only node names can be
/// composed from another value. In particular a credential cannot be copied
/// into a display name, a dialer target or a filesystem path.
final class _ProviderEdit {
  _ProviderEdit(this.path, this.operation, this.value, this.condition);

  static const _invalid = MihomoGroups.invalid;
  static const _switches = {
    'udp',
    'udp-over-tcp',
    'skip-cert-verify',
    'tls',
    'tfo',
    'mptcp',
  };
  static const _text = {
    'name',
    'dialer-proxy',
    'sni',
    'servername',
    'client-fingerprint',
    'ip-version',
    'interface-name',
    'name-cert-verify',
    'up',
    'down',
    'plugin-opts.mode',
    'plugin-opts.host',
    'plugin-opts.path',
    'ws-opts.path',
    'ws-opts.headers.Host',
    'grpc-opts.grpc-service-name',
  };
  static const defaults = <String, Object>{
    'tfo': false,
    'mptcp': false,
    'routing-mark': 0,
    'interface-name': '',
    'name-cert-verify': '',
    'ip-version': 'dual',
  };

  // Explicitly clearing an inherited option must remove the original value.
  // Corduit does not implement the corresponding non-default socket options.
  static void checkDefaults(Map<String, dynamic> node) {
    if (node['dialer-proxy'] == '') node.remove('dialer-proxy');
    for (final entry in defaults.entries) {
      if (!node.containsKey(entry.key)) continue;
      if (node[entry.key] != entry.value) throw _invalid;
      node.remove(entry.key);
    }
  }

  static final _conditional = RegExp(
    r'^\(\s*select\(\s*\.(type|port|name)\s*==\s*("(?:[^"\\]|\\.)*"|\d{1,5})\s*\)\s*\|\s*(\.[a-zA-Z0-9_.-]+)\s*\)\s*=\s*(.+)$',
  );
  static final _assignment = RegExp(r'^\.([a-zA-Z0-9_.-]+)\s*(\+=|=)\s*(.+)$');
  static final _delete = RegExp(r'^del\(\s*\.([a-zA-Z0-9_.-]+)\s*\)$');
  static final _prefix = RegExp(r'^("(?:[^"\\]|\\.)*")\s*\+\s*\.name$');
  static final _suffix = RegExp(r'^\.name\s*\+\s*("(?:[^"\\]|\\.)*")$');

  final List<String> path;
  final String operation;
  final Object? value;
  final (String, Object)? condition;

  static List<_ProviderEdit> parse(Object? expressions) {
    if (expressions == null) return const [];
    if (expressions is! List || expressions.length > 32) throw _invalid;
    return expressions.map(_compile).toList(growable: false);
  }

  static _ProviderEdit _compile(Object? input) {
    if (input is! String || input.length > 2048) throw _invalid;
    var text = input.trim();
    (String, Object)? condition;
    final select = _conditional.firstMatch(text);
    if (select != null) {
      final key = select[1]!;
      final test = _literal(select[2]!);
      if (test is! String && key != 'port') throw _invalid;
      condition = (key, test);
      text = '${select[3]} = ${select[4]}';
    }
    final assignment = _assignment.firstMatch(text);
    final field = assignment?[1] ?? _delete.firstMatch(text)?[1];
    if (field == null ||
        !_text.contains(field) &&
            !_switches.contains(field) &&
            field != 'routing-mark') {
      throw _invalid;
    }
    final path = field.split('.');
    if (assignment == null) {
      if (field == 'name') throw _invalid;
      return _ProviderEdit(path, 'delete', null, condition);
    }
    var op = assignment[2] == '+=' ? 'suffix' : 'assign';
    var rhs = assignment[3]!.trim();
    if (field == 'name' && op == 'assign') {
      final prefix = _prefix.firstMatch(rhs);
      final suffix = _suffix.firstMatch(rhs);
      if (prefix != null || suffix != null) {
        op = prefix != null ? 'prefix' : 'suffix';
        rhs = (prefix ?? suffix!)[1]!;
      }
    }
    if (op != 'assign' && field != 'name') throw _invalid;
    final value = _literal(rhs);
    if (_switches.contains(field) && value is! bool ||
        field == 'routing-mark' && value is! int ||
        _text.contains(field) &&
            value is! String &&
            !(value is int && (field == 'up' || field == 'down'))) {
      throw _invalid;
    }
    return _ProviderEdit(path, op, value, condition);
  }

  static Object _literal(String text) {
    if (!text.startsWith('"') &&
        text != 'true' &&
        text != 'false' &&
        !RegExp(r'^\d{1,10}$').hasMatch(text)) {
      throw _invalid;
    }
    try {
      final value = jsonDecode(text);
      if (value is String || value is int || value is bool) {
        return value as Object;
      }
    } on FormatException {
      // Never retain the source expression in an error.
    }
    throw _invalid;
  }

  void apply(Map<String, dynamic> node, _FilterBudget budget) {
    budget.spend(1 + (value is String ? (value as String).length : 1));
    final predicate = condition;
    if (predicate != null) {
      final (key, expected) = predicate;
      final actual = node[key];
      if (actual is! String && actual is! int) throw _invalid;
      // Mihomo compares the text of a port for numeric and quoted operands.
      if (actual.toString() != expected.toString()) return;
    }
    var target = node;
    for (var i = 0; i < path.length - 1; i++) {
      final key = path[i];
      if (!target.containsKey(key)) {
        if (operation == 'delete') return;
        target[key] = <String, dynamic>{};
      }
      final child = target[key];
      if (child is! Map<String, dynamic>) throw _invalid;
      target = child;
    }
    final field = path.last;
    if (operation == 'delete') {
      target.remove(field);
      return;
    }
    target[field] = switch (operation) {
      'prefix' => '$value${target[field]}',
      'suffix' => '${target[field]}$value',
      _ => value,
    };
    if (field == 'name' && (target[field] as String).length > 512) {
      throw _invalid;
    }
  }
}
