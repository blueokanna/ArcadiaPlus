import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/font_pack.dart';
import '../services/local_import_file.dart';
import '../theme/app_typography.dart';
import '../utils/app_memory_policy.dart';

enum AppFontMode { system, harmony, mixed, imported }

typedef _InstalledPack = ({String id, String name});

final class FontSettingsProvider extends ChangeNotifier {
  FontSettingsProvider() {
    ready = _restore();
  }

  late final Future<void> ready;
  static const _key = 'appTypography';
  static final _idPattern = RegExp(r'^[0-9a-f]{64}$');
  final _loaded = <String, AppTypography>{};
  // A registered face lives until the Flutter engine is destroyed.
  int _registeredBytes = 0;
  AppFontMode _mode = AppFontMode.system;
  _InstalledPack? _installed;
  bool _busy = true;
  bool _disposed = false;

  AppFontMode get mode => _mode;
  String? get installedName => _installed?.name;
  bool get busy => _busy;

  AppTypography typography(Locale locale) {
    final traditional =
        locale.scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    return switch (_mode) {
      AppFontMode.system => AppTypography.system,
      AppFontMode.harmony => AppTypography.harmony(traditional: traditional),
      AppFontMode.mixed => AppTypography.mixed(traditional: traditional),
      AppFontMode.imported => _loaded[_installed?.id] ?? AppTypography.system,
    };
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      if (saved == null) return;
      final data = jsonDecode(saved);
      if (data case {'id': final String id, 'name': final String name}
          when _idPattern.hasMatch(id)) {
        _installed = (id: id, name: name);
      }
      final mode = AppFontMode.values.asNameMap()[data['mode']];
      if (_installed case final pack? when mode == AppFontMode.imported) {
        // The OS may already be trimming while opening the first window.
        // Keep the saved pack selectable without expanding it on this launch.
        if (_disposed || AppMemoryPolicy.underPressure.value) return;
        await _loadInstalled(pack);
      }
      _mode = mode == AppFontMode.imported && _installed == null
          ? AppFontMode.system
          : mode ?? AppFontMode.system;
    } catch (_) {
      _mode = AppFontMode.system;
      _installed = null;
    } finally {
      _finish();
    }
  }

  Future<bool> select(AppFontMode next) async {
    if (_busy) return false;
    if (_mode == next) return true;
    final pack = _installed;
    if (next == AppFontMode.imported && pack == null) return importFont();
    _begin();
    try {
      if (next == AppFontMode.imported) await _loadInstalled(pack!);
      await _save(next, pack);
      _mode = next;
      return true;
    } finally {
      _finish();
    }
  }

  Future<bool> importFont() async {
    if (_busy) return false;
    _begin();
    try {
      final document = await LocalImportFile.pick(
        type: FileType.custom,
        harmonyMethod: 'pickFont',
        extensions: const ['ttf', 'otf', 'zip'],
      );
      if (document == null || _disposed) return false;
      final bytes = document.bytes;
      final id = await _load(bytes);
      if (_disposed) return false;
      final title = document.name
          .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
          .trim();
      final pack = (id: id, name: String.fromCharCodes(title.runes.take(100)));
      final path = await _packFile(id);
      final existed = await path.exists();
      await path.parent.create(recursive: true);
      final staging = await path.parent.createTemp('import-');
      try {
        final file = File('${staging.path}/pack');
        await file.writeAsBytes(bytes, flush: true);
        await file.rename(path.path);
      } finally {
        await _discard(staging, recursive: true);
      }
      final previous = _installed;
      try {
        await _save(AppFontMode.imported, pack);
      } catch (_) {
        if (!existed) await _discard(path);
        rethrow;
      }
      _installed = pack;
      _mode = AppFontMode.imported;
      if (previous != null && previous.id != id) {
        await _discard(File('${path.parent.path}/${previous.id}.pack'));
      }
      return true;
    } finally {
      _finish();
    }
  }

  Future<void> _loadInstalled(_InstalledPack pack) async {
    if (_loaded.containsKey(pack.id)) return;
    final file = await _packFile(pack.id);
    if (_disposed) return;
    await _load(file.path, expectedId: pack.id);
  }

  Future<String> _load(Object source, {String? expectedId}) async {
    final (id, pack) = await compute(_prepare, (
      source: source,
      expectedId: expectedId,
      loaded: _loaded.keys.toSet(),
      remaining: FontPack.maxExpandedBytes - _registeredBytes,
    ));
    if (pack == null || _disposed) return id;
    final aliases = <String>[];
    for (final faces in pack.faces.values) {
      if (_disposed) return id;
      final alias = 'ArcadiaImported-$id-${aliases.length}';
      final loader = FontLoader(alias);
      for (final face in faces) {
        _registeredBytes += face.length;
        loader.addFont(Future.value(ByteData.sublistView(face)));
      }
      await loader.load();
      faces.clear();
      aliases.add(alias);
    }
    _loaded[id] = AppTypography(
      aliases.first,
      aliases.skip(1).toList(growable: false),
    );
    return id;
  }

  static Future<void> _discard(
    FileSystemEntity file, {
    bool recursive = false,
  }) async {
    try {
      await file.delete(recursive: recursive);
    } on FileSystemException {
      // Cleanup must not hide the result of the font installation.
    }
  }

  static (String, FontPack?) _prepare(
    ({Object source, String? expectedId, Set<String> loaded, int remaining})
    input,
  ) {
    // Restores pass only the path to this isolate. The encoded file is never
    // materialized in the UI isolate or copied into an isolate message.
    final Uint8List bytes;
    if (input.source case final Uint8List data) {
      bytes = data;
    } else {
      final file = File(input.source as String).openSync();
      try {
        final length = file.lengthSync();
        if (length > FontPack.maxFaceBytes) {
          throw const FormatException('Invalid saved font size');
        }
        bytes = file.readSync(length);
      } finally {
        file.closeSync();
      }
    }
    final id = sha256.convert(bytes).toString();
    if (input.expectedId != null && id != input.expectedId) {
      throw const FormatException('Invalid saved font');
    }
    if (input.loaded.contains(id)) return (id, null);
    return (id, FontPack.decode(bytes, remainingBytes: input.remaining));
  }

  static Future<File> _packFile(String id) async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/imported-fonts/$id.pack');
  }

  static Future<void> _save(AppFontMode mode, _InstalledPack? pack) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _key,
      jsonEncode({
        'mode': mode.name,
        if (pack != null) 'id': pack.id,
        if (pack != null) 'name': pack.name,
      }),
    );
    if (!saved) {
      throw const FileSystemException('Could not save font preferences');
    }
  }

  void _begin() {
    _busy = true;
    notifyListeners();
  }

  void _finish() {
    _busy = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
