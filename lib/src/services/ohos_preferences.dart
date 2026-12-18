import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../utils/serial_task_queue.dart';

/// The UI process owns preferences. The VPN extension reads only staged files.
final class OhosPreferences extends SharedPreferencesStorePlatform {
  OhosPreferences({this.directory = getApplicationSupportDirectory});

  static void register() =>
      SharedPreferencesStorePlatform.instance = OhosPreferences();

  final Future<Directory> Function() directory;
  final _operations = SerialTaskQueue();
  static const _codec = StandardMessageCodec();
  static final _defaultFilter = PreferencesFilter(prefix: 'flutter.');

  Future<File> _file() async =>
      File('${(await directory()).path}/preferences.bin');

  Future<Map<String, Object>> _read(File file) async {
    if (!await file.exists()) return {};
    final bytes = await file.readAsBytes();
    final values = _codec.decodeMessage(ByteData.sublistView(bytes)) as Map;
    return Map<String, Object>.from(values);
  }

  Future<bool> _mutate(void Function(Map<String, Object>) apply) =>
      _operations.run(() async {
        final file = await _file();
        final data = await _read(file);
        apply(data);
        final staging = File('${file.path}.tmp');
        try {
          final bytes = _codec.encodeMessage(data)!;
          await staging.writeAsBytes(Uint8List.sublistView(bytes), flush: true);
          await staging.rename(file.path);
          return true;
        } on FileSystemException {
          if (await staging.exists()) await staging.delete();
          rethrow;
        }
      });

  static bool _matches(PreferencesFilter filter, String key) =>
      key.startsWith(filter.prefix) &&
      (filter.allowList?.contains(key) ?? true);

  @override
  Future<Map<String, Object>> getAll() =>
      getAllWithParameters(GetAllParameters(filter: _defaultFilter));

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => _operations.run(() async {
    final data = await _read(await _file());
    data.removeWhere((key, _) => !_matches(parameters.filter, key));
    return data;
  });

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _mutate((data) => data[key] = value);

  @override
  Future<bool> remove(String key) => _mutate((data) => data.remove(key));

  @override
  Future<bool> clear() =>
      clearWithParameters(ClearParameters(filter: _defaultFilter));

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) => _mutate(
    (data) => data.removeWhere((key, _) => _matches(parameters.filter, key)),
  );
}
