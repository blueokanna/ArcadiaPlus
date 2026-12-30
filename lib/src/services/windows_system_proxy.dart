import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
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

  /// Before the new profile is running, a separate local proxy may be the
  /// only route to its HTTPS rule feeds. Never bootstrap through ourselves.
  Future<String? Function(Uri)> ruleProxy() async {
    final state = await read();
    final server = (state['server'] as String).trim().toLowerCase();
    final loopback = RegExp(r'^(?:127\.0\.0\.1|localhost):(\d{1,5})$')
        .firstMatch(server);
    if (loopback == null ||
        !enabled(state) ||
        (state['flags'] as int) & 4 != 0 ||
        int.parse(loopback[1]!) == 0 ||
        int.parse(loopback[1]!) > 65535 ||
        await isManaged()) {
      return (_) => null;
    }
    final bypass = _normalizedEntries(state['bypass'])
        .where((s) => s != '<local>')
        .map((s) {
          final pattern = RegExp.escape(s)
              .replaceAll(r'\*', '.*')
              .replaceAll(r'\?', '.');
          return RegExp('^$pattern\$');
        })
        .toList();
    final noProxy = Platform.environment['NO_PROXY'] ?? '';
    return (uri) {
      final host = uri.host.toLowerCase();
      if (uri.scheme != 'https' ||
          !host.contains('.') ||
          host.endsWith('.local') ||
          host.endsWith('.localhost') ||
          InternetAddress.tryParse(host) != null ||
          noProxy.split(',').any((entry) {
            final suffix = entry.trim().toLowerCase().replaceFirst(
              RegExp(r'^\.'),
              '',
            );
            return suffix == '*' ||
                host == suffix ||
                host.endsWith('.$suffix') ||
                '$host:${uri.port}' == suffix;
          }) ||
          bypass.any(
            (p) =>
                p.hasMatch(host) ||
                p.hasMatch('$host:${uri.port}') ||
                p.hasMatch('https://$host'),
          )) {
        return null;
      }
      return server;
    };
  }

  static List<String> _normalizedEntries(Object? value) => (value as String)
      .split(';')
      .map((entry) => entry.trim().toLowerCase())
      .where((entry) => entry.isNotEmpty)
      .toList(growable: false);

  // WinINET may retain dormant server/PAC strings after their flags are off.
  // Compare the selected modes and their active values, not unused cache data.
  static bool _matches(
    Map<String, Object> expected,
    Map<String, Object> actual,
  ) {
    final flags = expected['flags'] as int;
    return flags == actual['flags'] &&
        (flags & 2 == 0 ||
            (listEquals(
                  _normalizedEntries(expected['server']),
                  _normalizedEntries(actual['server']),
                ) &&
                listEquals(
                  _normalizedEntries(expected['bypass']),
                  _normalizedEntries(actual['bypass']),
                ))) &&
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
    return legacyPort != null && _targets(current, legacyPort);
  }

  /// A corporate proxy or a different local client may also enable WinINET.
  Future<bool> isManaged() => _changes.run(() async {
    final file = await _snapshotFile();
    if (!await file.exists()) return false;
    return _owns(_readSnapshot(await file.readAsString()), await read(), null);
  });

  Future<void> enable(String endpoint, String bypass) => _changes.run(() async {
    final previous = await read();
    final file = await _snapshotFile();
    final Map? saved = await file.exists()
        ? _readSnapshot(await file.readAsString())
        : null;
    final original = saved == null ? previous : _validate(saved);
    final port = Uri.parse('http://$endpoint').port;
    final alreadyOwned = saved is Map && _owns(saved, previous, port);
    // Keep the user's active exceptions while the local endpoint is selected.
    // Derive each update from the snapshot so removed app entries stay removed.
    final base = alreadyOwned ? original : previous;
    final effectiveBypass = <String>{
      ..._normalizedEntries(bypass),
      if (enabled(base)) ..._normalizedEntries(base['bypass']),
    }.join(';');
    final desired = <String, Object>{
      'flags': 3,
      'server': endpoint,
      'bypass': effectiveBypass,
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
    // Another client can take over while the recovery snapshot is flushed.
    if (!_matches(previous, await read())) {
      throw const FileSystemException('Windows proxy changed during setup');
    }
    try {
      await _apply(desired);
    } catch (_) {
      // A failed verification can indicate a partial WinINET update or a new
      // owner. Only undo an active endpoint attributable to this call.
      final current = await read();
      if (enabled(current) &&
          listEquals(
            _normalizedEntries(current['server']),
            _normalizedEntries(endpoint),
          ) &&
          (listEquals(
                _normalizedEntries(current['bypass']),
                _normalizedEntries(effectiveBypass),
              ) ||
              listEquals(
                _normalizedEntries(current['bypass']),
                _normalizedEntries(previous['bypass']),
              )) &&
          ((current['flags'] as int) & 4 == 0 ||
              current['autoConfigUrl'] == previous['autoConfigUrl'])) {
        await _apply(previous);
      }
      rethrow;
    }
  });

  Future<void> restoreOwned(int legacyPort) =>
      _changes.run(() => _disable(legacyPort: legacyPort));

  Future<void> disable() => _changes.run(_disable);

  Future<void> _disable({int? legacyPort}) async {
    final file = await _snapshotFile();
    if (!await file.exists()) return;
    final saved = _readSnapshot(await file.readAsString());
    final current = await read();
    if (_owns(saved, current, legacyPort)) {
      await _apply(_validate(saved));
    }
    await file.delete();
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
