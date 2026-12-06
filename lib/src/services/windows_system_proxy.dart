import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/serial_task_queue.dart';

/// Applies and restores the user's WinINET LAN configuration.
class WindowsSystemProxy {
  WindowsSystemProxy({
    this.channel = const MethodChannel('com.arcadiaplus/windows_proxy'),
    Future<File> Function()? snapshotFile,
  }) : _snapshotFile = snapshotFile ?? _defaultSnapshot;

  final MethodChannel channel;
  final Future<File> Function() _snapshotFile;
  final _changes = SerialTaskQueue();

  static Future<File> _defaultSnapshot() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/windows-proxy-connection.json');
  }

  Future<Map<String, Object>> read() async {
    final result = await channel.invokeMapMethod<String, Object>('read');
    return _validate(result);
  }

  static Map<String, Object> _validate(Object? raw) {
    if (raw is! Map ||
        raw['flags'] is! int ||
        (raw['flags'] as int) < 0 ||
        (raw['flags'] as int) > 15 ||
        raw['server'] is! String ||
        raw['bypass'] is! String ||
        raw['autoConfigUrl'] is! String) {
      throw const FormatException('Invalid saved Windows proxy connection');
    }
    return {
      'flags': raw['flags'] as int,
      'server': raw['server'] as String,
      'bypass': raw['bypass'] as String,
      'autoConfigUrl': raw['autoConfigUrl'] as String,
    };
  }

  static bool enabled(Map<String, Object> state) =>
      (state['flags'] as int) & 2 != 0 &&
      (state['server'] as String).trim().isNotEmpty;

  // WinINET may retain dormant server/PAC strings after their flags are off.
  // Compare the selected modes and their active values, not unused cache data.
  static bool _matches(
    Map<String, Object> expected,
    Map<String, Object> actual,
  ) {
    final flags = expected['flags'] as int;
    return flags == actual['flags'] &&
        (flags & 2 == 0 ||
            (expected['server'] == actual['server'] &&
                expected['bypass'] == actual['bypass'])) &&
        (flags & 4 == 0 ||
            expected['autoConfigUrl'] == actual['autoConfigUrl']);
  }

  Future<void> _apply(Map<String, Object> state) async {
    await channel.invokeMethod<void>('apply', state);
    if (!_matches(state, await read())) {
      throw const FileSystemException(
        'Windows did not retain the proxy settings',
      );
    }
  }

  static Map _readSnapshot(String source) {
    final saved = jsonDecode(source);
    _validate(saved);
    if (saved is Map &&
        saved.containsKey('managed') &&
        saved['managed'] is! List) {
      throw const FormatException('Invalid Windows proxy recovery state');
    }
    return saved as Map;
  }

  static bool _owns(Map saved, Map<String, Object> current, int? legacyPort) {
    if (saved['managed'] case final List configurations) {
      return configurations.any((state) => _matches(_validate(state), current));
    }
    return legacyPort == null || _targets(current, legacyPort);
  }

  Future<void> enable(String endpoint, String bypass) => _changes.run(() async {
    final previous = await read();
    final file = await _snapshotFile();
    final Map? saved = await file.exists()
        ? _readSnapshot(await file.readAsString())
        : null;
    final original = saved == null ? previous : _validate(saved);
    final port = Uri.parse('http://$endpoint').port;
    final alreadyOwned = saved is Map && _owns(saved, previous, port);
    final desired = <String, Object>{
      'flags': 3,
      'server': endpoint,
      'bypass': bypass,
      'autoConfigUrl': '',
    };
    // Keep both owned states until Windows has committed the new endpoint.
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        ...(alreadyOwned ? original : previous),
        'managed': [desired, if (alreadyOwned) previous],
      }),
      flush: true,
    );
    await temporary.rename(file.path);
    try {
      await _apply(desired);
    } catch (_) {
      await _apply(previous);
      rethrow;
    }
  });

  Future<void> restoreOwned(int legacyPort) =>
      _changes.run(() => _disable(legacyPort: legacyPort));

  Future<void> disable() => _changes.run(_disable);

  Future<void> _disable({int? legacyPort}) async {
    final file = await _snapshotFile();
    if (!await file.exists() && legacyPort != null) return;
    final current = await read();
    if (await file.exists()) {
      final saved = _readSnapshot(await file.readAsString());
      final original = _validate(saved);
      if (_owns(saved, current, legacyPort)) {
        await _apply(original);
        await file.delete();
        return;
      }
      await file.delete();
      if (legacyPort != null) return;
    }
    if (enabled(current)) {
      await _apply({...current, 'flags': ((current['flags'] as int) & ~2) | 1});
    }
  }

  Future<bool> targets(int port) async => _targets(await read(), port);

  static bool _targets(Map<String, Object> state, int port) {
    if (!enabled(state)) return false;
    return (state['server'] as String).split(';').any((entry) {
      final endpoint = entry.split('=').last.trim();
      final uri = Uri.tryParse('http://$endpoint');
      return uri != null &&
          uri.port == port &&
          (uri.host == '127.0.0.1' ||
              uri.host == 'localhost' ||
              uri.host == '::1' ||
              uri.host == '[::1]');
    });
  }
}
