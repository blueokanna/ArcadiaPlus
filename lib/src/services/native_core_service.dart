import 'dart:io' show Platform, Directory, File, FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' show setGeoipDatabasePath;
import 'package:arcadiaplus/src/rust/frb_generated.dart';

enum NativeCoreStatus { idle, initializing, ready, failed }

/// Owns native library diagnostics and flutter_rust_bridge initialization.
class NativeCoreService extends ChangeNotifier {
  NativeCoreService._();

  static final NativeCoreService instance = NativeCoreService._();

  static const MethodChannel _androidChannel = MethodChannel(
    'com.arcadiaplus/proxy',
  );

  static const String _geoIpAsset = 'assets/Country.mmdb';
  static const String _wintunAsset = 'assets/wintun/wintun.dll';

  NativeCoreStatus _status = NativeCoreStatus.idle;
  String? _lastError;
  String? _geoIpError;
  String? _geoIpDatabasePath;
  Future<bool>? _pendingInitialization;
  Future<void>? _pendingGeoIp;

  NativeCoreStatus get status => _status;
  bool get isReady => _status == NativeCoreStatus.ready;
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
        await _installWintunLibrary();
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
      final result = await _androidChannel.invokeMapMethod<String, dynamic>(
        'getNativeLibraryInfo',
      );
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

  /// An idle dashboard needs the bridge but no routing database. All engine
  /// entry points await the same installation before constructing a router.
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

  /// Places the bundled Wintun driver where the engine loads it from.
  ///
  /// TUN mode on Windows needs `wintun.dll`, which is not part of Windows.
  /// The engine loads the driver — and downloads it when it is missing —
  /// **only from beside the executable** (0.2.5 dropped the per-user and
  /// working-directory search: the TUN path runs elevated, so a DLL in a
  /// directory the same user can write would be loaded with the
  /// administrator token). Staging therefore has exactly one destination; a
  /// read-only install directory is a fact to report, not a reason to write
  /// a copy the engine would never open.
  Future<void> _installWintunLibrary() async {
    if (!Platform.isWindows) return;
    try {
      final data = await rootBundle.load(_wintunAsset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (bytes.isEmpty) {
        throw const FormatException('bundled wintun.dll is empty');
      }

      final executableDirectory = File(Platform.resolvedExecutable).parent;
      final beside = File(
        '${executableDirectory.path}${Platform.pathSeparator}wintun.dll',
      );
      if (await _writeIfChanged(beside, bytes)) {
        debugPrint('wintun.dll staged at ${beside.path}');
        return;
      }
      debugPrint(
        'wintun.dll could not be staged beside the executable '
        '(${executableDirectory.path} is not writable); TUN then asks the '
        'engine to download it, which needs the same directory to be '
        'writable.',
      );
    } catch (error) {
      debugPrint(
        'wintun.dll staging failed; the engine may download it instead: $error',
      );
    }
  }

  /// Writes [bytes] only when the target is absent or different.
  ///
  /// The comparison is content-based rather than length-based so a driver
  /// upgrade that happens to keep its size still lands, and an unchanged
  /// binary is not rewritten on every start (which anti-virus suites read as
  /// suspicious behaviour). Returns whether the target now holds [bytes].
  Future<bool> _writeIfChanged(File target, Uint8List bytes) async {
    try {
      if (target.existsSync()) {
        final existing = await target.readAsBytes();
        if (existing.length == bytes.length && _bytesEqual(existing, bytes)) {
          return true;
        }
      }
      final temporary = File('${target.path}.tmp');
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _bytesEqual(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  static int _fingerprint(Uint8List bytes) {
    var hash = 0xcbf29ce484222325;
    for (final byte in bytes) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    return hash;
  }
}
