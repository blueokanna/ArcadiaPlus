import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:path_provider/path_provider.dart';

import '../utils/serial_task_queue.dart';

/// Manages the GNOME settings that belong to the application's system proxy.
final class GnomeSystemProxy {
  GnomeSystemProxy({
    Future<File> Function()? snapshotFile,
    Future<ProcessResult> Function(List<String>)? run,
  }) : _snapshotFile = snapshotFile ?? _defaultSnapshot,
       _run = run ?? ((arguments) => Process.run('gsettings', arguments));

  static const _base = 'org.gnome.system.proxy';
  static const _keys = <String, List<String>>{
    'httpHost': ['$_base.http', 'host'],
    'httpPort': ['$_base.http', 'port'],
    'httpsHost': ['$_base.https', 'host'],
    'httpsPort': ['$_base.https', 'port'],
    'socksHost': ['$_base.socks', 'host'],
    'socksPort': ['$_base.socks', 'port'],
    'bypass': [_base, 'ignore-hosts'],
    'mode': [_base, 'mode'],
  };

  final Future<File> Function() _snapshotFile;
  final Future<ProcessResult> Function(List<String>) _run;
  final _changes = SerialTaskQueue();

  static Future<File> _defaultSnapshot() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/gnome-proxy-snapshot.json');
  }

  Future<String> _command(List<String> arguments) async {
    final result = await _run(arguments);
    if (result.exitCode != 0) {
      throw ProcessException(
        'gsettings',
        arguments.take(3).toList(),
        result.stderr.toString().trim(),
        result.exitCode,
      );
    }
    return result.stdout.toString().trim();
  }

  Future<Map<String, String>> _read() async {
    final entries = await Future.wait(
      _keys.entries.map((entry) async {
        return MapEntry(entry.key, await _command(['get', ...entry.value]));
      }),
    );
    return Map.fromEntries(entries);
  }

  Future<void> _apply(
    Map<String, String> values,
    Map<String, String> current,
  ) async {
    for (final key in _keys.keys) {
      if (values[key] != current[key]) {
        await _command(['set', ..._keys[key]!, values[key]!]);
      }
    }
    if (!mapEquals(values, await _read())) {
      throw StateError('GNOME did not retain the proxy settings');
    }
  }

  static Map<String, String> _decode(Object? value) {
    if (value is! Map || _keys.keys.any((key) => value[key] is! String)) {
      throw const FormatException('Invalid GNOME proxy recovery state');
    }
    return {for (final key in _keys.keys) key: value[key] as String};
  }

  static String _variantString(String value) {
    final quote = value.contains("'") ? '"' : "'";
    final escaped = value
        .replaceAll(r'\', r'\\')
        .replaceAll(quote, '\\$quote')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAll('\t', r'\t');
    return '$quote$escaped$quote';
  }

  Future<bool> enabled() => _changes.run(() async {
    final recovery = await _load(await _snapshotFile());
    if (recovery == null) return false;
    final current = await _read();
    return current['mode'] == "'manual'" && mapEquals(recovery.target, current);
  });

  Future<void> enable(String host, int port, List<String> bypass) =>
      _changes.run(() async {
        final file = await _snapshotFile();
        final previous = await _read();
        final recovery = await _load(file);
        final owned = recovery != null && _owns(recovery, previous);
        final original = owned ? recovery.original : previous;
        final ignore = {'localhost', '127.0.0.0/8', '::1', ...bypass};
        final target = {
          'httpHost': _variantString(host),
          'httpPort': '$port',
          'httpsHost': _variantString(host),
          'httpsPort': '$port',
          'socksHost': _variantString(host),
          'socksPort': '$port',
          'bypass': '[${ignore.map(_variantString).join(', ')}]',
          'mode': "'manual'",
        };
        await _save(file, original, target, previous);
        if (!mapEquals(previous, await _read())) {
          throw StateError('GNOME proxy settings changed during setup');
        }
        try {
          await _apply(target, previous);
          await _save(file, original, target, null);
        } catch (_) {
          final live = await _read();
          if (_matchesTransition(live, target, previous)) {
            await _apply(previous, live);
            if (owned) {
              await _save(file, original, previous, null);
            } else {
              await file.delete();
            }
          }
          rethrow;
        }
      });

  Future<void> restore() => _changes.run(() async {
    final file = await _snapshotFile();
    final recovery = await _load(file);
    if (recovery == null) return;
    final current = await _read();
    if (_owns(recovery, current)) {
      // Keep both states recoverable if a write fails halfway through restore.
      await _save(file, recovery.original, recovery.original, current);
      await _apply(recovery.original, current);
    }
    await file.delete();
  });

  static bool _matchesTransition(
    Map<String, String> value,
    Map<String, String> target,
    Map<String, String> previous,
  ) => _keys.keys.every(
    (key) => value[key] == target[key] || value[key] == previous[key],
  );

  static bool _owns(_Recovery recovery, Map<String, String> current) =>
      switch (recovery.previous) {
        final previous? => _matchesTransition(
          current,
          recovery.target,
          previous,
        ),
        null => mapEquals(current, recovery.target),
      };

  static Future<_Recovery?> _load(File file) async {
    if (!await file.exists()) return null;
    final saved = jsonDecode(await file.readAsString());
    if (saved is! Map) {
      throw const FormatException('Invalid GNOME proxy snapshot');
    }
    return (
      original: _decode(saved['original']),
      target: _decode(saved['target']),
      previous: saved['previous'] == null ? null : _decode(saved['previous']),
    );
  }

  static Future<void> _save(
    File file,
    Map<String, String> original,
    Map<String, String> target,
    Map<String, String>? previous,
  ) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'original': original,
        'target': target,
        'previous': previous,
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }
}

typedef _Recovery = ({
  Map<String, String> original,
  Map<String, String> target,
  Map<String, String>? previous,
});
