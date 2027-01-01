import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/string_preference.dart';
import '../utils/serial_task_queue.dart';

enum NavigationEffect {
  material,
  liquidGlass,
  gaussian,
  aeroGlass,
  solid;

  bool get translucent => this != material && this != solid;
}

@immutable
class NavigationAppearance {
  const NavigationAppearance({
    this.effect = NavigationEffect.material,
    this.blur = 12,
    this.lift = 12,
    this.tint = .35,
    this.elasticity = .7,
    this.bottomOnWide = false,
  });

  static const maxBlur = 32.0;
  static const maxLift = 96.0;
  final NavigationEffect effect;
  final double blur;
  final double lift;
  final double tint;
  final double elasticity;
  final bool bottomOnWide;

  static double _limit(Object? value, double max, double fallback) =>
      value is num && value.isFinite
      ? value.toDouble().clamp(0.0, max)
      : fallback;

  NavigationAppearance copyWith({
    NavigationEffect? effect,
    double? blur,
    double? lift,
    double? tint,
    double? elasticity,
    bool? bottomOnWide,
  }) => NavigationAppearance(
    effect: effect ?? this.effect,
    blur: _limit(blur, maxBlur, this.blur),
    lift: _limit(lift, maxLift, this.lift),
    tint: _limit(tint, 1, this.tint),
    elasticity: _limit(elasticity, 1, this.elasticity),
    bottomOnWide: bottomOnWide ?? this.bottomOnWide,
  );

  factory NavigationAppearance.fromJson(Map<String, dynamic> json) {
    const defaults = NavigationAppearance();
    return defaults.copyWith(
      effect: NavigationEffect.values.asNameMap()[json['effect']],
      blur: _limit(json['blur'], maxBlur, defaults.blur),
      lift: _limit(json['lift'], maxLift, defaults.lift),
      tint: _limit(json['tint'], 1, defaults.tint),
      elasticity: _limit(json['elasticity'], 1, defaults.elasticity),
      bottomOnWide: json['bottomOnWide'] == true,
    );
  }

  Map<String, Object> toJson() => {
    'effect': effect.name,
    'blur': blur,
    'lift': lift,
    'tint': tint,
    'elasticity': elasticity,
    'bottomOnWide': bottomOnWide,
  };
}

/// Apply slider updates in memory immediately. Persist one record per gesture
/// and drain unfinished edits when the window loses focus.
class NavigationPreferences extends ChangeNotifier with WidgetsBindingObserver {
  NavigationPreferences() {
    WidgetsBinding.instance.addObserver(this);
    ready = _load();
  }

  static const key = 'navigation_appearance';
  final _writes = SerialTaskQueue();
  late final Future<void> ready;
  NavigationAppearance _value = const NavigationAppearance();
  NavigationAppearance get value => _value;
  var _committed = const NavigationAppearance();
  bool _disposed = false;
  bool _loading = true;
  bool get loading => _loading;
  bool _saveFailed = false;
  bool get saveFailed => _saveFailed;
  Timer? _timer;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get(key);
      final data = raw is String ? jsonDecode(raw) : null;
      if (data is Map<String, dynamic>) {
        _value = _committed = NavigationAppearance.fromJson(data);
      }
    } on Exception catch (error) {
      debugPrint('Navigation appearance unavailable: $error');
    } finally {
      _loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  void update(NavigationAppearance next, {bool preview = false}) {
    if (_loading || _disposed) return;
    _timer?.cancel();
    _value = next;
    _saveFailed = false;
    notifyListeners();
    if (preview) {
      _timer = Timer(const Duration(milliseconds: 250), flush);
    } else {
      unawaited(_save());
    }
  }

  void flush() {
    if (_timer == null) return;
    _timer!.cancel();
    _timer = null;
    unawaited(_save());
  }

  Future<void> _save() {
    _timer = null;
    final snapshot = _value;
    return _writes.run(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await writeStringPreference(prefs, key, jsonEncode(snapshot.toJson()));
        _committed = snapshot;
      } catch (error) {
        debugPrint('Navigation appearance write failed: $error');
        if (!_disposed && identical(snapshot, _value)) {
          _value = _committed;
          _saveFailed = true;
          notifyListeners();
        }
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    flush();
    super.dispose();
  }
}
