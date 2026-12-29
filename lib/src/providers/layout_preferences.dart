import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/serial_task_queue.dart';

enum ViewLayout { automatic, list, grid }

enum LayoutPage {
  proxies('proxy_node_columns'),
  profileImport('profile_import_columns');

  const LayoutPage(this.key);
  final String key;
}

class LayoutPreferences extends ChangeNotifier {
  LayoutPreferences() {
    _loaded = _load();
  }

  final _values = <LayoutPage, ViewLayout>{};
  final _writes = SerialTaskQueue();
  late final Future<void> _loaded;
  bool _disposed = false;

  ViewLayout layout(LayoutPage page) => _values[page] ?? ViewLayout.automatic;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final page in LayoutPage.values) {
        final value = prefs.get(page.key);
        if (value is int && value >= 0 && value < ViewLayout.values.length) {
          _values[page] = ViewLayout.values[value];
        }
      }
      if (!_disposed) notifyListeners();
    } on Exception {
      // Automatic layout is usable while preferences are unavailable.
    }
  }

  Future<void> setLayout(LayoutPage page, ViewLayout value) =>
      _writes.run(() async {
        await _loaded;
        if (_disposed || layout(page) == value) return;
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.setInt(page.key, value.index)) {
          throw StateError('Could not save layout preference');
        }
        if (_disposed) return;
        _values[page] = value;
        notifyListeners();
      });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
