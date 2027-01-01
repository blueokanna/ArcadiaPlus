import 'package:arcadiaplus/src/rust/api.dart' as api;

import '../rust/types.dart' show LogWindowDto;

import 'native_core_service.dart';
import 'service_diagnostics.dart';

abstract interface class LogSource {
  Future<List<String>> read();
  Future<void> clear();
}

extension LogWindows on LogSource {
  Future<LogWindowDto> window(int offset, String level) async {
    if (this is NativeLogSource && NativeCoreService.instance.isReady) {
      return api.getLogWindow(
        offset: offset,
        level: level,
        diagnostics: ServiceDiagnostics.entries,
      );
    }
    // Startup diagnostics are available even if the shared library failed to load.
    final lines = await read();
    final pattern = RegExp(r'^(?:\[[^\]]+\] )?\[(INFO|WARN|ERROR)\]');
    const levels = ['all', 'info', 'warn', 'error'];
    final minimum = levels.indexOf(level);
    final filtered = minimum == 0
        ? lines
        : lines.where((line) {
            final match = pattern.firstMatch(line);
            return match != null &&
                levels.indexOf(match[1]!.toLowerCase()) >= minimum;
          }).toList();
    final total = filtered.length;
    final first = total == 0 ? 0 : offset.clamp(0, total - 1) ~/ 20 * 20;
    final end = total - first;
    return LogWindowDto(
      total: total,
      offset: first,
      lines: filtered.sublist((end - 20).clamp(0, end), end),
    );
  }
}

class NativeLogSource implements LogSource {
  const NativeLogSource();

  void _checkReady() {
    if (!NativeCoreService.instance.isReady) {
      throw StateError('Native core is not ready');
    }
  }

  @override
  Future<List<String>> read() async {
    if (!NativeCoreService.instance.isReady &&
        ServiceDiagnostics.entries.isNotEmpty) {
      return ServiceDiagnostics.entries;
    }
    _checkReady();
    return (await window(0, 'all')).lines;
  }

  @override
  Future<void> clear() async {
    if (NativeCoreService.instance.isReady) await api.clearLogs();
    ServiceDiagnostics.clear();
  }
}
