import 'package:shared_preferences/shared_preferences.dart';

/// The plugin updates its cache before the platform confirms a write. Restore
/// both if persistence or the file operation paired with it fails. Callers
/// serialize changes to the same key.
Future<void> writeStringPreference(
  SharedPreferences prefs,
  String key,
  String? value, {
  Future<void> Function()? afterWrite,
}) async {
  final previous = prefs.get(key);
  Future<bool> write(String? data) =>
      data == null ? prefs.remove(key) : prefs.setString(key, data);
  try {
    if (!await write(value)) throw StateError('Could not save $key');
    await afterWrite?.call();
  } catch (_) {
    if (!await write(previous is String ? previous : null)) {
      throw StateError('Could not restore $key');
    }
    rethrow;
  }
}
