import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/services/proxy_selection_service.dart';

abstract final class ProfileSelections {
  static String _prefix(String profileId) =>
      'profile.${Uri.encodeComponent(profileId)}.selection.';

  static String key(String? profileId, String group) => profileId == null
      ? 'selected_proxy_$group'
      : '${_prefix(profileId)}${Uri.encodeComponent(group)}';

  /// Only the extension has the new group's membership during a live reload.
  static Future<Map<String, String>> saved(String? profileId) async {
    if (profileId == null) return const {};
    final prefs = await SharedPreferences.getInstance();
    final prefix = _prefix(profileId);
    final selections = <String, String>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      final value = prefs.get(key);
      if (value is! String || value.isEmpty) continue;
      try {
        final group = Uri.decodeComponent(key.substring(prefix.length));
        if (group.isNotEmpty) selections[group] = value;
      } on ArgumentError {
        continue;
      } on FormatException {
        continue;
      }
    }
    return selections;
  }

  static String groupKey(String? profileId) => profileId == null
      ? 'selected_proxy_group'
      : 'profile.${Uri.encodeComponent(profileId)}.selectedGroup';

  /// Restore before opening listeners, including selectors whose screen has
  /// never been visited. Unscoped legacy choices cannot identify their profile.
  static Future<void> restore(String profileId, ProxyEngine engine) async {
    final prefs = await SharedPreferences.getInstance();
    final selection = ProxySelectionService(engine);
    for (final selector in await engine.groups()) {
      if (selector.groupType != 'selector' || selector.proxies.isEmpty) {
        continue;
      }
      final group = selector.tag;
      final members = selector.proxies;
      final saved = prefs.getString(key(profileId, group));
      final member = members.contains(saved) ? saved! : members.first;
      final result = await selection.select(
        group,
        member,
        isCurrent: () => true,
      );
      if (result == null || result.error != null || result.member != member) {
        throw StateError('Cannot restore routing group "$group" to "$member"');
      }
    }
  }
}
