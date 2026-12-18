import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:arcadiaplus/src/services/update_service.dart';

enum UpdateState {
  idle,
  checking,
  available,
  downloading,
  ready,
  installing,
  error,
}

class UpdateProvider extends ChangeNotifier {
  UpdateProvider({UpdateService? service})
    : _service = service ?? UpdateService() {
    Future<void>.microtask(() => check(silent: true));
  }

  final UpdateService _service;
  UpdateState _state = UpdateState.idle;
  AvailableUpdate? _availableUpdate;
  File? _downloadedFile;
  UpdateAsset? _downloadedAsset;
  UpdatePackage? _activePackage;
  Object? _lastError;
  double _downloadProgress = 0;
  bool _hasChecked = false;
  bool _disposed = false;
  UpdateInstallResult? _installResult;

  UpdateState get state => _state;
  AvailableUpdate? get availableUpdate => _availableUpdate;
  Object? get lastError => _lastError;
  double get downloadProgress => _downloadProgress;
  UpdateInstallResult? get installResult => _installResult;
  String? get downloadedPath => _downloadedFile?.path;
  UpdatePackage? get activePackage =>
      _activePackage ?? _availableUpdate?.asset?.package;
  bool get canUseFallback =>
      _availableUpdate?.fallbackAsset != null &&
      (activePackage != _availableUpdate?.fallbackAsset?.package ||
          _state == UpdateState.error);
  bool get busy =>
      _state == UpdateState.checking ||
      _state == UpdateState.downloading ||
      _state == UpdateState.installing;

  UpdateInstallException? get installError {
    final error = _lastError;
    return error is UpdateInstallException ? error : null;
  }

  bool get hasChecked => _hasChecked;

  Future<void> check({bool silent = false}) async {
    if (_disposed || busy) return;
    _state = UpdateState.checking;
    _lastError = null;
    _publish();
    try {
      final update = await _service.checkForUpdate();
      final primary = update?.asset;
      final fallback = update?.fallbackAsset;
      if (!_matchesDownload(primary) && !_matchesDownload(fallback)) {
        _downloadedFile = null;
        _downloadedAsset = null;
      }
      _availableUpdate = update;
      _installResult = null;
      _activePackage = null;
      _hasChecked = true;
      _state = _availableUpdate == null
          ? UpdateState.idle
          : UpdateState.available;
    } catch (error) {
      _lastError = error;
      _state = silent ? UpdateState.idle : UpdateState.error;
      debugPrint('Update check failed: $error');
    }
    _publish();
  }

  Future<void> downloadAndInstall({bool useFallback = false}) async {
    final update = useFallback ? _availableUpdate?.fallback : _availableUpdate;
    if (_disposed || busy || update == null || !update.canDownload) return;
    final asset = update.asset!;
    _activePackage = asset.package;
    try {
      final cached = _matchesDownload(asset) ? _downloadedFile : null;
      _state = UpdateState.downloading;
      _downloadProgress = 0;
      _lastError = null;
      _installResult = null;
      _publish();
      if (cached == null || !await cached.exists()) {
        _downloadedFile = null;
        _downloadedAsset = null;
        _downloadedFile = await _service.download(
          update,
          onProgress: (progress) {
            _downloadProgress = progress.clamp(0, 1);
            _publish();
          },
        );
        _downloadedAsset = asset;
      }
      if (_disposed) return;
      _state = UpdateState.installing;
      _publish();
      _installResult = await _service.install(_downloadedFile!, update);
      _state = UpdateState.ready;
    } catch (error) {
      if (error is UpdateInstallException &&
          error.block == UpdateInstallBlock.invalidDownload) {
        _downloadedFile = null;
        _downloadedAsset = null;
      }
      _lastError = error;
      _state = UpdateState.error;
    }
    _publish();
  }

  bool _matchesDownload(UpdateAsset? asset) =>
      asset != null &&
      _downloadedAsset?.name == asset.name &&
      _downloadedAsset?.sha256 == asset.sha256;

  void _publish() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
