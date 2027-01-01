/// Startup failures can occur before the native logger exists. Keep a bounded
/// process-local history so the logs screen includes the cause of a rollback.
abstract final class ServiceDiagnostics {
  static final _entries = <String>[];
  static List<String> get entries => List.unmodifiable(_entries);

  // Parser and native errors may quote entire rules, URLs or node options.
  // Only pass through known, source-free diagnostics to the startup log.
  static String profileFailure(Object error) {
    if (error is FormatException) {
      final message = error.message;
      if (RegExp(r'^Invalid profile syntax at line \d+, column \d+$')
              .hasMatch(message) ||
          message == 'Invalid profile metadata' ||
          message == 'The engine rejected the profile or its rule sets.') {
        return message;
      }
      if (message.startsWith('Required routing data unavailable:')) {
        return 'Required routing data unavailable. Check the rule sets.';
      }
      return 'The active profile failed validation. Check its nodes and rules.';
    }
    if (error is StateError &&
        (error.message == 'Active profile changed during startup' ||
            error.message ==
                'The profile changed while preparing rule sets.')) {
      return error.message;
    }
    return 'Could not initialize the active profile. Check the configuration and local files.';
  }

  static void failure(String detail) =>
      _record('ERROR', 'Service startup', detail);

  static void warning(String detail) => _record('WARN', 'DNS', detail);

  static void maintenance(String detail) =>
      _record('WARN', 'Profile refresh', detail);

  static void _record(String level, String source, String detail) {
    final timestamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll('T', ' ');
    final message = detail.replaceAll(RegExp(r'[\r\n]+'), ' ');
    _entries.add(
      '[$timestamp] [$level] $source: ${message.length > 2048 ? message.substring(0, 2048) : message}',
    );
    if (_entries.length > 32) _entries.removeAt(0);
  }

  static void clear() => _entries.clear();
}
