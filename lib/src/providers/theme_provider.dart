import 'dart:async';

import 'package:arcadia_expressive/material.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';

import '../services/wallpaper_color.dart';
import '../theme/app_typography.dart';
import '../utils/app_lifecycle.dart';

enum DynamicColorSource { system, wallpaper, mixed }

typedef _SystemPalette = ({Color seed, ColorScheme light, ColorScheme dark});

class ThemeProvider extends ChangeNotifier {
  static const customTheme = 'custom';
  static const String _themeKey = 'selected_theme';
  static const String _customColorKey = 'custom_theme_argb';
  static const String _dynamicColorsKey = 'use_dynamic_colors';
  static const String _colorSourceKey = 'dynamic_color_source';

  String _selectedTheme = AppTheme.defaultTheme;
  _SystemPalette? _customPalette;
  bool _useDynamicColors = false;
  bool _systemChecked = false;
  bool _systemReading = false;
  _SystemPalette? _systemPalette;
  DynamicColorSource _colorSource = DynamicColorSource.system;
  final Future<Color?> Function(String?) _readWallpaper;
  String? _wallpaperPath;
  Color? _wallpaperColor;
  int _wallpaperRevision = 0;
  bool _wallpaperLoading = false;
  bool _wallpaperReading = false;
  _SystemPalette? _wallpaperSchemes;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _pendingSave = Future<void>.value();

  ThemeProvider({Future<Color?> Function(String?)? readWallpaper})
    : _readWallpaper = readWallpaper ?? WallpaperColor.read {
    AppLifecycle.instance.active.addListener(_onForegroundChanged);
    _loadSettings();
  }

  @override
  void dispose() {
    _disposed = true;
    AppLifecycle.instance.active.removeListener(_onForegroundChanged);
    super.dispose();
  }

  String get selectedTheme => _selectedTheme;
  Color? get customColor => _customPalette?.seed;
  bool get useDynamicColors => _useDynamicColors;
  DynamicColorSource get colorSource => _colorSource;
  bool get wallpaperColorAvailable => _wallpaperColor != null;
  bool get wallpaperColorLoading => _wallpaperLoading;

  bool? get dynamicColorAvailable =>
      _systemChecked ? _systemPalette != null : null;

  bool get _usesWallpaper =>
      _useDynamicColors && _colorSource != DynamicColorSource.system;
  bool get hasDynamicPalette =>
      _useDynamicColors &&
      (_systemPalette != null || (_usesWallpaper && _wallpaperColor != null));

  void setWallpaperPath(String? path) {
    if (_wallpaperPath == path || _disposed) return;
    _wallpaperPath = path;
    _requestWallpaper();
  }

  void setColorSource(DynamicColorSource source) {
    if (_disposed || source == _colorSource) return;
    _revision++;
    _colorSource = source;
    _saveSettings();
    _refreshColors();
    notifyListeners();
  }

  void _onForegroundChanged() {
    if (AppLifecycle.instance.isActive) _refreshColors();
  }

  void _refreshColors() {
    if (_useDynamicColors && !_systemReading) unawaited(_refreshSystem());
    _requestWallpaper();
  }

  Future<void> _refreshSystem() async {
    _systemReading = true;
    final palette = await _readSystemPalette();
    _systemReading = false;
    if (_disposed || (_systemChecked && _systemPalette == palette)) return;
    _systemChecked = true;
    _systemPalette = palette;
    if (_useDynamicColors) notifyListeners();
  }

  static Future<_SystemPalette?> _readSystemPalette() async {
    try {
      final core = await DynamicColorPlugin.getCorePalette();
      if (core != null) {
        final light = core.toColorScheme();
        return (
          seed: light.primary,
          light: AppTheme.harmonizedDynamic(light)!,
          dark: AppTheme.harmonizedDynamic(
            core.toColorScheme(brightness: Brightness.dark),
          )!,
        );
      }
      final accent = await DynamicColorPlugin.getAccentColor();
      if (accent != null) return _expressivePalette(accent);
    } on PlatformException {
      return null;
    }
    return null;
  }

  void _requestWallpaper() {
    _wallpaperRevision++;
    _wallpaperLoading = _usesWallpaper && _wallpaperColor == null;
    if (_usesWallpaper && !_wallpaperReading) unawaited(_refreshWallpaper());
  }

  Future<void> _refreshWallpaper() async {
    _wallpaperReading = true;
    var revision = _wallpaperRevision;
    Color? color;
    do {
      revision = _wallpaperRevision;
      try {
        color = await _readWallpaper(_wallpaperPath);
      } on Exception {
        color = null;
      }
    } while (!_disposed && _usesWallpaper && revision != _wallpaperRevision);
    _wallpaperReading = false;
    if (_disposed || !_usesWallpaper || revision != _wallpaperRevision) return;
    final changed = _wallpaperLoading || _wallpaperColor != color;
    _wallpaperLoading = false;
    if (!changed) return;
    _wallpaperColor = color;
    notifyListeners();
  }

  (ColorScheme?, ColorScheme?) dynamicSchemes() {
    if (!_useDynamicColors) return (null, null);
    final wallpaper = _wallpaperColor;
    final system = _systemPalette;
    if (!_usesWallpaper || wallpaper == null) {
      return (system?.light, system?.dark);
    }
    final seed = _colorSource == DynamicColorSource.mixed && system != null
        ? Color.lerp(system.seed, wallpaper, .5)!
        : wallpaper;
    if (_wallpaperSchemes?.seed != seed) {
      _wallpaperSchemes = _expressivePalette(seed);
    }
    final palette = _wallpaperSchemes!;
    return (palette.light, palette.dark);
  }

  static _SystemPalette _expressivePalette(Color seed) => (
    seed: seed,
    light: ColorScheme.fromSeed(
      seedColor: seed,
      dynamicSchemeVariant: DynamicSchemeVariant.expressive,
    ),
    dark: ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.expressive,
    ),
  );

  // Available themes
  List<String> get availableThemes => AppTheme.allThemes;

  String getThemeDisplayName(String themeName) {
    return AppTheme.getThemeDisplayName(themeName);
  }

  Color getThemeSeedColor(String themeName) {
    return AppTheme.getThemeSeedColor(themeName);
  }

  /// The palette a theme resolves to, for the picker's swatches.
  ColorScheme getThemePreviewScheme(String themeName, Brightness brightness) {
    return AppTheme.previewScheme(themeName, brightness);
  }

  /// The palette of the theme in use, for the settings row.
  ColorScheme get currentThemePreviewScheme =>
      AppTheme.previewScheme(_selectedTheme, _previewBrightness);

  /// The brightness the last built theme used. Defaults to light so the row
  /// has something plausible to draw before the first theme is built.
  Brightness _previewBrightness = Brightness.light;

  /// Remembers which brightness the app is actually in, so the settings row
  /// previews the theme the user is looking at rather than the other one.
  void setPreviewBrightness(Brightness brightness) {
    if (_previewBrightness == brightness) return;
    _previewBrightness = brightness;
  }

  void setTheme(String themeName) {
    if (!_disposed &&
        !_useDynamicColors &&
        _selectedTheme != themeName &&
        availableThemes.contains(themeName)) {
      _revision++;
      _selectedTheme = themeName;
      _saveSettings();
      notifyListeners();
    }
  }

  void setCustomColor(Color color) {
    if (_disposed || _useDynamicColors) return;
    final seed = Color(color.toARGB32() | 0xff000000);
    if (_customPalette?.seed == seed && _selectedTheme == customTheme) return;
    _revision++;
    if (_customPalette?.seed != seed) _customPalette = _expressivePalette(seed);
    _selectedTheme = customTheme;
    _saveSettings();
    notifyListeners();
  }

  void setUseDynamicColors(bool useDynamic) {
    if (!_disposed && _useDynamicColors != useDynamic) {
      _revision++;
      _useDynamicColors = useDynamic;
      _saveSettings();
      _refreshColors();
      notifyListeners();
    }
  }

  Future<void> _loadSettings() async {
    final revision = _revision;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || revision != _revision) return;
      final saved = prefs.getString(_themeKey);
      final argb = prefs.getInt(_customColorKey);
      if (argb != null && argb >= 0xff000000 && argb <= 0xffffffff) {
        _customPalette = _expressivePalette(Color(argb));
      }
      _selectedTheme =
          (saved == customTheme && _customPalette != null) ||
              availableThemes.contains(saved)
          ? saved!
          : AppTheme.defaultTheme;
      _useDynamicColors = prefs.getBool(_dynamicColorsKey) ?? false;
      _colorSource =
          DynamicColorSource.values
              .where(
                (source) => source.name == prefs.getString(_colorSourceKey),
              )
              .firstOrNull ??
          DynamicColorSource.system;
      _refreshColors();
      notifyListeners();
    } catch (error) {
      debugPrint('Unable to load theme preferences: $error');
    }
  }

  void _saveSettings() {
    final selected = _selectedTheme;
    final dynamic = _useDynamicColors;
    final source = _colorSource.name;
    final argb = customColor?.toARGB32();
    // Preserve selection order even when the platform store responds slowly.
    _pendingSave = _pendingSave
        .then((_) async {
          final prefs = await SharedPreferences.getInstance();
          if ((argb != null && !await prefs.setInt(_customColorKey, argb)) ||
              !await prefs.setString(_themeKey, selected) ||
              !await prefs.setBool(_dynamicColorsKey, dynamic) ||
              !await prefs.setString(_colorSourceKey, source)) {
            throw StateError('Theme preferences were not saved');
          }
        })
        .catchError((Object error) {
          debugPrint('Unable to save theme preferences: $error');
        });
  }

  ThemeData getCurrentTheme(
    Brightness brightness, {
    AppTypography typography = AppTypography.bundled,
  }) {
    final (light, dark) = dynamicSchemes();
    final palette = _selectedTheme == customTheme ? _customPalette : null;
    final scheme = brightness == Brightness.light
        ? light ?? palette?.light
        : dark ?? palette?.dark;
    return scheme == null
        ? AppTheme.createTheme(
            _selectedTheme,
            brightness,
            typography: typography,
          )
        : AppTheme.createDynamicTheme(
            scheme,
            brightness,
            typography: typography,
          );
  }

  // Cycle to next theme
  void cycleTheme() {
    final currentIndex = availableThemes.indexOf(_selectedTheme);
    final nextIndex = (currentIndex + 1) % availableThemes.length;
    setTheme(availableThemes[nextIndex]);
  }
}
