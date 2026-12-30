import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/wallpaper_service.dart';

/// Owns the wallpaper: which picture, how far it is blurred, how far it is
/// dimmed, and whether it is drawn at all.
///
/// The provider is deliberately the only thing that writes the record: the
/// backdrop widget reads it, the settings screen edits it, and neither touches
/// the file that [WallpaperService] keeps in step with the stored path.
class WallpaperProvider extends ChangeNotifier with WidgetsBindingObserver {
  /// Stored settings are written on a slider drag, which fires many times a
  /// second. Persisting every frame would trade disk writes for nothing, so
  /// writes are coalesced over this window and the UI still updates at once.
  static const Duration saveDebounce = Duration(milliseconds: 250);

  WallpaperSettings _settings = const WallpaperSettings();
  WallpaperSettings _committed = const WallpaperSettings();
  bool _saveFailed = false;
  bool _isLoading = true;
  bool _isPicking = false;
  Object? _lastError;
  Timer? _pendingSave;
  late final Future<void> ready;

  WallpaperSettings get settings => _settings;

  /// True until the stored record and its image path have been checked.
  bool get isLoading => _isLoading;
  bool get saveFailed => _saveFailed;

  /// True while the picker dialog is open.
  bool get isPicking => _isPicking;

  /// The last failure, for the settings screen to report. Cleared on the next
  /// successful action.
  Object? get lastError => _lastError;

  /// Whether this platform can show a wallpaper at all.
  ///
  /// `Image.file` has no file system behind it on the web, so the feature is
  /// absent there rather than broken.
  static bool get isSupported => !kIsWeb;

  /// Whether the picture should be drawn.
  bool get isVisible => _settings.isVisible;

  /// Sigma of the gaussian blur applied to the picture.
  double get blur => _settings.blur;

  /// Alpha of the scrim between the picture and the interface.
  double get dim => _settings.dim;

  /// Framing: which part of the picture the interface shows.
  double get alignmentX => _settings.alignmentX;
  double get alignmentY => _settings.alignmentY;
  double get zoom => _settings.zoom;

  String? get imagePath => _settings.imagePath;

  WallpaperProvider() {
    WidgetsBinding.instance.addObserver(this);
    ready = _load();
  }

  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    flush();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  Future<void> _load() async {
    try {
      final stored = await StorageService.instance.getWallpaperSettings();
      if (stored.hasImage &&
          !await WallpaperService.instance.isReadable(stored.imagePath!)) {
        debugPrint('Stored wallpaper is no longer available');
        _settings = stored.copyWith(imagePath: null);
        await StorageService.instance.saveWallpaperSettings(_settings);
      } else {
        _settings = stored;
      }
    } catch (error) {
      debugPrint('Failed to load the wallpaper settings: $error');
      _lastError = error;
    } finally {
      _committed = _settings;
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Shows the picker and stores what it returns.
  ///
  /// Returns true when a new picture was stored, so the caller can report
  /// success without re-reading the provider.
  Future<bool> pickImage() async {
    if (!isSupported || _isPicking) return false;

    _isPicking = true;
    _lastError = null;
    notifyListeners();

    try {
      await ready;
      if (_disposed) return false;
      final service = WallpaperService.instance;
      final path = await service.pickAndStore();
      if (path == null) return false;
      if (_disposed) {
        await service.discard(path);
        return false;
      }

      final previous = _settings.imagePath;
      final next = _settings.copyWith(
        imagePath: path,
        mode: BackgroundMode.image,
        alignmentX: 0,
        alignmentY: 0,
        zoom: WallpaperSettings.minZoom,
      );
      try {
        await _commit(next);
      } catch (_) {
        await service.discard(path);
        rethrow;
      }
      if (previous != null && previous != path) {
        await service.discard(previous);
      }
      return true;
    } catch (error) {
      debugPrint('Failed to store the picked wallpaper: $error');
      _lastError = error;
      return false;
    } finally {
      _isPicking = false;
      notifyListeners();
    }
  }

  Future<void> setBackground({
    BackgroundMode? mode,
    PetalShape? shape,
    bool? animateShapes,
  }) async {
    await ready;
    if (_disposed || _isPicking) return;
    if (mode == BackgroundMode.image && !_settings.hasImage) return;
    final next = _settings.copyWith(
      mode: mode,
      shape: shape,
      animateShapes: animateShapes,
    );
    _pendingSave?.cancel();
    _pendingSave = null;
    _settings = next;
    _saveFailed = false;
    notifyListeners();
    await _writePreview(next, reportFailure: true);
  }

  // Storage orders the writes. A rejected edit can only roll back its own
  // preview, and the destination must be the last successful revision.
  Future<void> _writePreview(
    WallpaperSettings next, {
    bool reportFailure = false,
  }) async {
    try {
      await StorageService.instance.saveWallpaperSettings(next);
      _committed = next;
    } catch (error) {
      if (!_disposed && identical(_settings, next)) {
        _settings = _committed;
        _saveFailed = !reportFailure;
        notifyListeners();
      }
      if (reportFailure) rethrow;
      debugPrint('Failed to save wallpaper adjustments: $error');
    }
  }

  void setBlur(double value) {
    if (_isLoading || _isPicking || _disposed) return;
    _settings = _settings.copyWith(blur: value);
    _scheduleSave();
  }

  void setDim(double value) {
    if (_isLoading || _isPicking || _disposed) return;
    _settings = _settings.copyWith(dim: value);
    _scheduleSave();
  }

  /// Moves and magnifies the picture: which part of it the interface shows.
  ///
  /// The three values travel together because a gesture that pans and pinches
  /// at once produces all of them in one frame; writing them as one record
  /// keeps the backdrop and the settings preview on the same revision instead
  /// of racing between three notifications.
  void setFraming({
    required double alignmentX,
    required double alignmentY,
    required double zoom,
  }) {
    if (_isLoading || _isPicking || _disposed) return;
    final next = _settings.copyWith(
      alignmentX: alignmentX,
      alignmentY: alignmentY,
      zoom: zoom,
    );
    if (next.alignmentX == _settings.alignmentX &&
        next.alignmentY == _settings.alignmentY &&
        next.zoom == _settings.zoom) {
      return;
    }
    _settings = next;
    _scheduleSave();
  }

  /// Centres the picture at fill scale, which is what "no framing chosen"
  /// means and what a first-time image gets.
  void resetFraming() {
    setFraming(alignmentX: 0, alignmentY: 0, zoom: WallpaperSettings.minZoom);
  }

  /// Magnifies the picture around the point the alignment already holds fixed.
  void setZoom(double value) {
    setFraming(
      alignmentX: _settings.alignmentX,
      alignmentY: _settings.alignmentY,
      zoom: value,
    );
  }

  /// Forgets the picture and deletes the app's copy of it.
  Future<void> clearImage() async {
    await ready;
    if (_isPicking || _disposed) return;
    final previous = _settings.imagePath;
    if (previous == null) return;
    _isPicking = true;
    _lastError = null;
    notifyListeners();

    try {
      await _commit(_settings.copyWith(imagePath: null));
      await WallpaperService.instance.discard(previous);
    } catch (error) {
      debugPrint('Failed to remove the wallpaper: $error');
      _lastError = error;
    } finally {
      _isPicking = false;
      notifyListeners();
    }
  }

  Future<void> _commit(WallpaperSettings next) async {
    final hadPendingSave = _pendingSave != null;
    _pendingSave?.cancel();
    _pendingSave = null;
    try {
      await StorageService.instance.saveWallpaperSettings(next);
      _settings = _committed = next;
      _saveFailed = false;
    } catch (_) {
      if (hadPendingSave && !_disposed) _scheduleSave();
      rethrow;
    }
  }

  /// Coalesces the writes a slider drag would otherwise make: one write per
  /// gesture instead of one per frame.
  void _scheduleSave() {
    _saveFailed = false;
    _pendingSave?.cancel();
    _pendingSave = Timer(saveDebounce, flush);
    notifyListeners();
  }

  void flush() {
    if (_pendingSave == null) return;
    _pendingSave!.cancel();
    _pendingSave = null;
    unawaited(_writePreview(_settings));
  }
}
