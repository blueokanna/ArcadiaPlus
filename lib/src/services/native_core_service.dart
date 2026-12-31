import 'dart:io' show Platform, Directory, File, FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart'
    show coreHeapBytes, setGeoipDatabasePath;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';

enum NativeCoreStatus { idle, initializing, ready, failed }

/// Owns native library diagnostics and calivene initialization.
class NativeCoreService extends ChangeNotifier {
  NativeCoreService._();

  static final NativeCoreService instance = NativeCoreService._();

  static const MethodChannel _androidChannel = MethodChannel(
    'com.arcadiaplus/proxy',
  );

  static const String _geoIpAsset = 'assets/Country.mmdb';

  NativeCoreStatus _status = NativeCoreStatus.idle;
  String? _lastError;
  String? _geoIpError;
  String? _geoIpDatabasePath;
  Future<bool>? _pendingInitialization;
  Future<void>? _pendingGeoIp;

  NativeCoreStatus get status => _status;
  bool get isReady => _status == NativeCoreStatus.ready;
  int? readCoreHeap() => isReady ? coreHeapBytes().toInt() : null;
  bool get isInitializing => _status == NativeCoreStatus.initializing;
  String? get lastError => _lastError;
  String? get geoIpError => _geoIpError;

  /// The unpacked `Country.mmdb` path, or `null` before installation.
  ///
  /// The HarmonyOS extension process runs its own engine and must be told
  /// where the database is: paths, not objects, are what crosses between the
  /// app's processes.
  String? get geoIpDatabasePath => _geoIpDatabasePath;

  Future<bool> initialize({int maxAttempts = 3}) {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be positive');
    }
    if (isReady) return Future.value(true);

    final pending = _pendingInitialization;
    if (pending != null) {
      return pending;
    }

    final initialization = _initialize(maxAttempts);
    _pendingInitialization = initialization;
    return initialization.whenComplete(() => _pendingInitialization = null);
  }

  Future<bool> _initialize(int maxAttempts) async {
    _setStatus(NativeCoreStatus.initializing);
    _lastError = null;

    final androidDiagnostic = await _readAndroidDiagnostic();
    if (androidDiagnostic != null) {
      debugPrint(androidDiagnostic);
    }

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        await RustLib.init();
        _lastError = null;
        _setStatus(NativeCoreStatus.ready);
        debugPrint('Native core initialized on attempt $attempt.');
        return true;
      } catch (error, stackTrace) {
        _lastError = error.toString();
        debugPrint(
          'Native core initialization failed '
          '(attempt $attempt/$maxAttempts): $error',
        );
        debugPrintStack(stackTrace: stackTrace);

        if (attempt < maxAttempts) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }

    if (androidDiagnostic != null && _lastError != null) {
      _lastError = '$androidDiagnostic\n$_lastError';
    }
    _setStatus(NativeCoreStatus.failed);
    return false;
  }

  Future<String?> _readAndroidDiagnostic() async {
    if (!Platform.isAndroid) {
      return null;
    }

    try {
      final result = await _androidChannel
          .invokeMapMethod<String, dynamic>('getNativeLibraryInfo')
          .timeout(const Duration(seconds: 3));
      if (result == null || result['loaded'] == true) {
        return null;
      }

      final error = result['error']?.toString();
      return error == null || error.isEmpty
          ? 'Android could not load the native core.'
          : 'Android native loader: $error';
    } on MissingPluginException {
      return 'Android native diagnostics channel is unavailable.';
    } catch (error) {
      return 'Android native diagnostics failed: $error';
    }
  }

  void _setStatus(NativeCoreStatus value) {
    _status = value;
    notifyListeners();
  }

  /// Configuration, validation and reload share one in-flight installation
  /// when the active engine or its effective routing and DNS policy need it.
  Future<void> prepareGeoIp() {
    if (!isReady) throw StateError('Native core is not ready');
    if (_geoIpDatabasePath != null) return Future.value();
    return _pendingGeoIp ??= _installGeoIpDatabase().whenComplete(() {
      _pendingGeoIp = null;
    });
  }

  /// Register desktop assets in place. Packaged mobile assets need a real
  /// filesystem path before Corduit or a VPN extension can open them.
  Future<void> _installGeoIpDatabase() async {
    try {
      if (Platform.isWindows || Platform.isLinux) {
        final executable = File(Platform.resolvedExecutable);
        final asset = File.fromUri(
          executable.uri.resolve('data/flutter_assets/$_geoIpAsset'),
        );
        if (await asset.exists()) {
          await setGeoipDatabasePath(path: asset.path);
          _geoIpDatabasePath = asset.path;
          _geoIpError = null;
          return;
        }
      }
      if (Platform.isAndroid) {
        final path = await _androidChannel.invokeMethod<String>(
          'installGeoIpAsset',
        );
        if (path != null) {
          await setGeoipDatabasePath(path: path);
          _geoIpDatabasePath = path;
          _geoIpError = null;
          return;
        }
      }
      final data = await rootBundle.load(_geoIpAsset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (bytes.isEmpty) {
        throw const FormatException('bundled GeoIP database is empty');
      }

      final support = await getApplicationSupportDirectory();
      final directory = Directory(
        '${support.path}${Platform.pathSeparator}geoip',
      );
      await directory.create(recursive: true);
      final target = File(
        '${directory.path}${Platform.pathSeparator}Country.mmdb',
      );
      final stamp = File('${target.path}.stamp');
      final installed = await _readStamp(stamp);
      final fingerprint = '${_fingerprint(bytes)}:${bytes.length}';

      if (installed == fingerprint &&
          await target.exists() &&
          await target.length() == bytes.length) {
        debugPrint('GeoIP database already installed at ${target.path}');
      } else {
        final temporary = File('${target.path}.tmp');
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(target.path);
        await stamp.writeAsString(fingerprint, flush: true);
        debugPrint('GeoIP database installed at ${target.path}');
      }

      await setGeoipDatabasePath(path: target.path);
      _geoIpDatabasePath = target.path;
      _geoIpError = null;
    } catch (error) {
      _geoIpError = error.toString();
      debugPrint('GeoIP database unavailable, GEOIP rules stay inert: $error');
    }
  }

  Future<String?> _readStamp(File stamp) async {
    try {
      return (await stamp.readAsString()).trim();
    } on FileSystemException {
      return null;
    }
  }

  static int _fingerprint(Uint8List bytes) {
    var hash = 0xcbf29ce484222325;
    for (final byte in bytes) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    return hash;
  }
}
