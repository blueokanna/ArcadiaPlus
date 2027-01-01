import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as rust_api;
import 'package:arcadiaplus/src/rust/types.dart' show TunStatus;
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/serial_task_queue.dart';

import 'android_root_session.dart';
import 'gnome_system_proxy.dart';
import 'ip_probe_client.dart';
import 'proxy_selection_events.dart';
import 'ohos_vpn_client.dart';
import 'storage_service.dart';
import 'windows_system_proxy.dart';

enum ProxyMode { global, rule, direct }

/// A disconnected tunnel never owns a descriptor, including during startup.
typedef AndroidVpnSnapshot = ({
  int fd,
  int session,
  String? fingerprint,
  bool protectDns,
});

AndroidVpnSnapshot decodeAndroidVpnSnapshot(Object? value) {
  if (value is Map<Object?, Object?>) {
    final session = value['session'];
    if (session is! int || session < 0) {
      throw const FormatException('Invalid Android VPN session');
    }
    if (value['isRunning'] == false) {
      return (fd: -1, session: session, fingerprint: null, protectDns: false);
    }
    final fd = value['fd'];
    final fingerprint = value['fingerprint'];
    final protectDns = value['protectDns'];
    if (value['isRunning'] == true &&
        session > 0 &&
        fd is int &&
        fd >= 0 &&
        fingerprint is String? &&
        protectDns is bool) {
      return (
        fd: fd,
        session: session,
        fingerprint: fingerprint,
        protectDns: protectDns,
      );
    }
  }
  throw const FormatException('Invalid Android VPN snapshot');
}

/// Sessions increase within the Android process that also hosts Flutter.
/// An out-of-order reply cannot reopen a retired session or replace a newer one.
final class AndroidVpnState {
  int _session = 0;
  int _fd = -1;
  int get session => _session;
  int get fd => _fd;

  bool accept(int session, int fd) {
    if (session < _session || (session == _session && fd >= 0 && fd != _fd)) {
      return false;
    }
    _session = session;
    _fd = fd;
    return true;
  }

  bool matches(AndroidVpnSnapshot snapshot) =>
      _fd >= 0 && _fd == snapshot.fd && _session == snapshot.session;
}

/// Mobile VPNs expose rule and global routing; desktop keeps direct mode.
abstract final class RoutingModes {
  static List<ProxyMode> available({bool? mobile}) =>
      (mobile ?? PlatformUtils.isMobile)
      ? const [ProxyMode.rule, ProxyMode.global]
      : const [ProxyMode.rule, ProxyMode.global, ProxyMode.direct];

  static ProxyMode restore(ProxyMode mode, {bool? mobile}) =>
      available(mobile: mobile).contains(mode) ? mode : ProxyMode.rule;
}

/// Owns the platform's own proxy and tunnel state.
///
/// Every switch in the app is a view of these three facts, and they are only
/// ever changed here: the app enabling the system proxy with the service, the
/// user flipping a switch, Android reporting a VPN it started, a routing mode
/// switch. Publishing each change is what keeps a switch from describing a
/// state the OS is not in — which is what happened when the service enabled
/// the system proxy on start-up and the network screen still said "off".
class PlatformProxyService extends ChangeNotifier {
  static final PlatformProxyService instance = PlatformProxyService._();
  PlatformProxyService._() {
    _setupMethodChannel();
  }

  static const MethodChannel _channel = MethodChannel('com.arcadiaplus/proxy');
  static const MethodChannel _ohosChannel = MethodChannel(
    'com.arcadiaplus/ohos_proxy',
  );

  bool _systemProxyEnabled = false;
  bool _tunModeEnabled = false;
  bool _nativeTunNeedsCleanup = false;
  ProxyMode _currentProxyMode = ProxyMode.rule;
  final _androidVpn = AndroidVpnState();
  late final _root = AndroidRootSession(
    (method, {protectDns = false}) => _channel
        .invokeMapMethod<Object?, Object?>(method, {'protectDns': protectDns}),
    notifyListeners,
  );
  final _modeChanges = SerialTaskQueue();
  final _macOSProxyChanges = SerialTaskQueue();
  final _windowsProxy = WindowsSystemProxy();
  final _gnomeProxy = GnomeSystemProxy();

  bool get systemProxyEnabled => _systemProxyEnabled;
  bool get tunModeEnabled => _tunModeEnabled;
  bool get tunNeedsCleanup => _nativeTunNeedsCleanup;
  ProxyMode get currentProxyMode => _currentProxyMode;
  int get vpnFd => _androidVpn.fd;
  int get androidVpnSession => _androidVpn.session;
  bool ownsAndroidVpn(AndroidVpnSnapshot snapshot) =>
      _tunModeEnabled && _androidVpn.matches(snapshot);
  bool get androidCaptureActive =>
      !_root.cleanupPending &&
      (_root.active || (_tunModeEnabled && vpnFd >= 0));
  bool get rootCapabilityReady => _root.ready;
  bool get rootEbpf => _root.ebpf;
  bool get rootBackendActive => _root.active;
  bool get rootBackendRequested => _root.requested;
  bool get rootCleanupPending => _root.cleanupPending;
  bool get rootSwitching => _root.switching;
  String? get rootCapabilityReason => _root.reason;
  Function(bool isRunning)? onVpnStatusChanged;

  Future<void> refreshRootCapability() async {
    if (Platform.isAndroid) await _modeChanges.run(_root.refresh);
  }

  Future<bool> restoreRootPreference({required bool enabled}) =>
      _modeChanges.run(() async {
        _root.requested = enabled;
        await _root.adopt();
        if (_root.cleanupPending && !await _root.stop()) return false;
        notifyListeners();
        return true;
      });

  Future<bool> setRootBackendEnabled(
    bool enabled, {
    required DnsSettings dns,
  }) => _modeChanges.run(() async {
    if (!Platform.isAndroid) return false;
    return _root.setEnabled(
      enabled,
      vpnEnabled: _tunModeEnabled,
      protectDns: dns.requireEncryptedDns,
      engineRunning: rust_api.isProxyRunning,
      stopVpn: _disableAndroidVpn,
      restoreVpn: () async {
        final restored = await _enableAndroidVpn(
          mode: _currentProxyMode,
          allowLan: await _configuredAllowLan(),
          protectDns: dns.requireEncryptedDns,
          interceptDns: dns.effectiveTunDnsMode != TunDnsMode.disabled,
        );
        if (!restored) onVpnStatusChanged?.call(false);
        return restored;
      },
    );
  });

  Future<bool> enableRootBackend({required bool protectDns}) =>
      _modeChanges.run(() => _root.start(protectDns: protectDns));

  Future<int> requestQuickSettingsTile() async {
    if (!Platform.isAndroid) return -1;
    return await _channel.invokeMethod<int>('requestQuickSettingsTile') ?? -1;
  }

  Future<AndroidVpnSnapshot> _vpnStatus({bool resume = false}) async =>
      decodeAndroidVpnSnapshot(
        await _channel.invokeMethod<Object?>('vpnStatus', {'resume': resume}),
      );

  /// Only explicit reattachment may resume a saved VPN. Status reads are passive.
  Future<AndroidVpnSnapshot?> attachAndroidCapture() =>
      _modeChanges.run(() async {
        if (!Platform.isAndroid) return null;
        final root = await _root.adopt();
        final snapshot = root
            ? (
                fd: -1,
                session: _androidVpn.session,
                fingerprint: _root.fingerprint,
                protectDns: _root.protectedDns,
              )
            : await _vpnStatus(resume: true);
        if (!_androidVpn.accept(snapshot.session, snapshot.fd)) return null;
        if (root ? !_root.active || _root.cleanupPending : vpnFd < 0) {
          _publish(tunEnabled: false);
          return null;
        }
        final mode = switch (await rust_api.getProxyMode()) {
          1 => ProxyMode.global,
          2 => ProxyMode.direct,
          3 => ProxyMode.rule,
          _ => throw const FormatException('Invalid Android routing mode'),
        };
        if (!root && !_androidVpn.matches(snapshot)) return null;
        _publish(tunEnabled: !root, mode: mode);
        return snapshot;
      });

  /// Records what the platform is doing now and tells the listeners.
  ///
  /// A no-op value does not notify: a mode switch touches the mode and the
  /// tunnel in one step, and rebuilding the UI for a value that did not move
  /// is exactly the kind of noise this class used to cause.
  void _publish({bool? systemProxy, bool? tunEnabled, ProxyMode? mode}) {
    var changed = false;
    if (systemProxy != null && systemProxy != _systemProxyEnabled) {
      _systemProxyEnabled = systemProxy;
      changed = true;
    }
    if (tunEnabled != null && tunEnabled != _tunModeEnabled) {
      _tunModeEnabled = tunEnabled;
      changed = true;
    }
    if (mode != null && mode != _currentProxyMode) {
      _currentProxyMode = mode;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static int _runtimeModeValue(ProxyMode mode) => switch (mode) {
    ProxyMode.global => 1,
    ProxyMode.direct => 2,
    ProxyMode.rule => 3,
  };

  /// Applies a routing mode to the engine and, only when a tunnel is up, to
  /// the platform's own routing state.
  ///
  /// The engine mode is the authority on every platform: inbounds, the TUN
  /// netstack and the VPN all funnel their connections through one router, so
  /// a mode switch never needs the tunnel restarted.
  Future<bool> configureProxyMode(ProxyMode mode) =>
      _modeChanges.run(() => _configureProxyMode(mode));

  Future<bool> _configureProxyMode(ProxyMode mode) async {
    if (PlatformUtils.isOHOS && _tunModeEnabled) {
      return setOhosProxyMode(mode);
    }
    final previous = _currentProxyMode;
    try {
      await rust_api.setProxyMode(mode: _runtimeModeValue(mode));
      if (_tunModeEnabled && !await _notifyTunnelMode(mode)) {
        throw StateError('Platform rejected ${mode.name} mode');
      }
      if (Platform.isWindows &&
          await rust_api.getProxyMode() != _runtimeModeValue(mode)) {
        throw StateError('The Windows router did not retain ${mode.name} mode');
      }
      _publish(mode: mode);
      return true;
    } catch (error) {
      try {
        await rust_api.setProxyMode(mode: _runtimeModeValue(previous));
        if (_tunModeEnabled) await _notifyTunnelMode(previous);
      } catch (rollbackError) {
        debugPrint('Failed to restore proxy mode: $rollbackError');
      }
      debugPrint('Failed to configure proxy mode: $error');
      return false;
    }
  }

  void _setupMethodChannel() {
    debugPrint('PlatformProxyService: Setting up MethodChannel handlers');

    _channel.setMethodCallHandler((call) async {
      debugPrint('PlatformProxyService: Received ${call.method}');

      switch (call.method) {
        case 'networkChanged':
          ProxySelectionEvents.applied('android-network');
          return null;
        case 'vpnStatusChanged':
          if (_root.handlesVpnDisconnect) return null;
          try {
            final snapshot = decodeAndroidVpnSnapshot(call.arguments);
            final running = snapshot.fd >= 0;
            if (!_androidVpn.accept(snapshot.session, snapshot.fd)) return null;
            _publish(tunEnabled: running);
            onVpnStatusChanged?.call(running);
          } on FormatException catch (error) {
            debugPrint('Ignoring malformed VPN event: $error');
          }
          return null;
        default:
          return null;
      }
    });

    _ohosChannel.setMethodCallHandler((call) async {
      if (call.method == 'vpnStopped' &&
          _ohosClient != null &&
          call.arguments == _ohosClient!.session) {
        _ohosClient = null;
        _publish(tunEnabled: false);
        onVpnStatusChanged?.call(false);
      }
      return null;
    });

    debugPrint('PlatformProxyService: MethodChannel handlers set up');
  }

  Future<void> preparePhysicalDns() =>
      _channel.invokeMethod<void>('preparePhysicalDns');

  /// Points the platform's proxy at the local mixed port.
  ///
  /// [httpPort] is the mixed port: it answers both plain HTTP and CONNECT,
  /// which is all a system proxy setting can express on every platform here.
  Future<bool> enableSystemProxy({
    required String host,
    required int httpPort,
    List<String> bypass = const [],
  }) async {
    try {
      if (Platform.isWindows) {
        return await _enableWindowsSystemProxy(host, httpPort, bypass);
      }
      if (Platform.isAndroid || PlatformUtils.isOHOS) {
        return false;
      }
      if (Platform.isMacOS) {
        return await _macOSProxyChanges.run(
          () => _enableMacOSSystemProxy(host, httpPort, bypass),
        );
      }
      if (Platform.isLinux) {
        await _gnomeProxy.enable(host, httpPort, bypass);
        _publish(systemProxy: true);
        return true;
      }
      return false;
    } catch (e) {
      lastSystemProxyError = e.toString();
      debugPrint('Failed to enable system proxy: $e');
      return false;
    }
  }

  Future<bool> disableSystemProxy() async {
    try {
      if (Platform.isWindows) {
        return await _disableWindowsSystemProxy();
      }
      if (Platform.isAndroid || PlatformUtils.isOHOS) {
        return true;
      }
      if (Platform.isMacOS) {
        await restoreMacOSSystemProxy();
        await checkSystemProxyStatus();
        return true;
      }
      if (Platform.isLinux) {
        await _gnomeProxy.restore();
        _publish(systemProxy: await _gnomeProxy.enabled());
        return true;
      }
      return false;
    } catch (e) {
      lastSystemProxyError = e.toString();
      debugPrint('Failed to disable system proxy: $e');
      return false;
    }
  }

  /// Starts the tunnel.
  ///
  /// [allowLan] decides whether private (LAN) ranges are captured by the
  /// tunnel. With it off they are left to the system's own routing, so LAN
  /// traffic never enters the engine; with it on the tunnel captures them and
  /// the rules decide where they go.
  Future<bool> enableTunMode({
    ProxyMode? mode,
    bool allowLan = true,
    bool protectDns = false,
    bool interceptDns = true,
  }) => _modeChanges.run(
    () => _enableTunMode(
      mode ?? _currentProxyMode,
      allowLan,
      protectDns,
      interceptDns,
    ),
  );

  Future<bool> _enableTunMode(
    ProxyMode mode,
    bool allowLan,
    bool protectDns,
    bool interceptDns,
  ) async {
    _lastTunError = null;
    try {
      if (Platform.isWindows) {
        return await _enableWindowsTun(mode);
      }
      if (Platform.isAndroid) {
        if (_root.hasResources) {
          _lastTunError =
              _root.reason ?? 'Stop root capture in Advanced Config first';
          return false;
        }
        return await _enableAndroidVpn(
          mode: mode,
          allowLan: allowLan,
          protectDns: protectDns,
          interceptDns: interceptDns,
        );
      }
      if (PlatformUtils.isOHOS) {
        return await _enableOhosVpn(mode: mode);
      }
      if (Platform.isMacOS || Platform.isLinux) {
        return await _enableDesktopTun(mode);
      }
      _lastTunError = 'This build has no system tunnel for this platform';
      return false;
    } catch (e) {
      _lastTunError = e.toString();
      debugPrint('Failed to enable TUN mode: $e');
      return false;
    }
  }

  Future<bool> disableTunMode() => _modeChanges.run(_disableTunMode);

  /// A full stop must be one native operation. A second, delayed global stop
  /// could otherwise shut down a new VPN after the old descriptor was freed.
  Future<bool> stopAndroidService(int session) => _modeChanges.run(() async {
    _lastTunError = null;
    if (!Platform.isAndroid || session != _androidVpn.session) return false;
    if (_root.hasResources && !await _root.stop()) return false;
    if (session != _androidVpn.session) return false;
    return _disableAndroidVpn(stopProxy: true);
  });

  Future<bool> _disableTunMode() async {
    _lastTunError = null;
    try {
      if (Platform.isAndroid) {
        if (_root.hasResources) {
          if (!await _root.stop()) return false;
          if (!_tunModeEnabled && vpnFd < 0) return true;
        }
        return await _disableAndroidVpn();
      }
      if (PlatformUtils.isOHOS) {
        return await _disableOhosVpn();
      }
      if (PlatformUtils.isDesktop) return await _disableDesktopTun();
      _lastTunError = 'This build has no system tunnel for this platform';
      return false;
    } catch (e) {
      _lastTunError = e.toString();
      debugPrint('Failed to disable TUN mode: $e');
      return false;
    }
  }

  String? lastSystemProxyError;

  Future<void> restoreWindowsSystemProxy(int legacyPort) async {
    await _windowsProxy.restoreOwned(legacyPort);
    _publish(systemProxy: await _readWindowsProxyEnabled());
  }

  /// Confirms the applied HTTP-capable listener is reachable before
  /// redirecting system traffic to it.
  Future<bool> useDesktopProxyListener(
    ProbeListener? listener,
    List<String> bypass,
  ) async {
    if (listener == null) {
      lastSystemProxyError = 'The proxy service has no running HTTP listener.';
      return false;
    }
    final host = localProxyHost(listener.host);
    try {
      final socket = await Socket.connect(
        host,
        listener.port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      lastSystemProxyError = null;
      final applied = await enableSystemProxy(
        host: host,
        httpPort: listener.port,
        bypass: bypass,
      );
      if (!applied) {
        lastSystemProxyError ??= 'The system proxy could not be applied. Check operating system permissions and desktop proxy support.';
      }
      return applied;
    } catch (e) {
      lastSystemProxyError =
          'Cannot reach the local proxy at $host:${listener.port}: $e';
      return false;
    }
  }

  /// Points WinINET at a verified local HTTP-capable listener.
  Future<bool> _enableWindowsSystemProxy(
    String host,
    int port,
    List<String> bypass,
  ) async {
    final endpointHost = host.contains(':') && !host.startsWith('[')
        ? '[$host]'
        : host;
    final endpoint = '$endpointHost:$port';
    try {
      final entries = <String>[
        ...expandBypassForGlobMatching(bypass, winInet: true),
        // WinINET's own shorthand for "any host name without a dot".
        '<local>',
      ];
      final override = _uniquePreservingOrder(entries).join(';');
      await _windowsProxy.enable(endpoint, override);
      lastSystemProxyError = null;
      _publish(systemProxy: true);
      return true;
    } catch (e) {
      lastSystemProxyError = 'Windows could not apply the system proxy: $e';
      debugPrint(lastSystemProxyError);
      return false;
    }
  }

  Future<bool> _disableWindowsSystemProxy() async {
    try {
      await _windowsProxy.disable();
      _publish(systemProxy: await _readWindowsProxyEnabled());
      return true;
    } catch (e) {
      debugPrint('Windows proxy disable error: $e');
      return false;
    }
  }

  /// Creates the adapter only when the process can actually do it.
  ///
  /// Wintun creates a kernel adapter, which needs an elevated token. The check
  /// happens here so a refusal becomes an instruction — "restart as
  /// administrator" — instead of an `Access is denied` code relayed from
  /// `Adapter::create`.
  Future<bool> _enableWindowsTun(ProxyMode mode) async {
    if (!await isProcessElevated()) {
      _lastTunError = windowsElevationRequired
          ? 'Administrator privileges are required to create the network adapter.'
          : 'Could not confirm Windows administrator privileges.';
      return false;
    }
    if (!await rust_api.isWintunAvailable()) {
      _lastTunError = 'Windows TUN requires a native x64 or ARM64 build.';
      return false;
    }
    return _enableDesktopTun(mode);
  }

  Future<void> restoreGnomeSystemProxy() async {
    await _gnomeProxy.restore();
    await checkSystemProxyStatus();
  }

  Future<void> restoreMacOSSystemProxy() =>
      _macOSProxyChanges.run(_disableMacOSSystemProxy);

  bool _acceptDesktopTunStatus(TunStatus status, {ProxyMode? appliedMode}) {
    final healthy = status.enabled && status.error == null;
    final needsCleanup = !healthy && status.interfaceName != null;
    final changedCleanup = _nativeTunNeedsCleanup != needsCleanup;
    final changedTun = _tunModeEnabled != healthy;
    _nativeTunNeedsCleanup = needsCleanup;
    _lastTunError = status.error;
    _publish(tunEnabled: healthy, mode: healthy ? appliedMode : null);
    if (changedCleanup && !changedTun) notifyListeners();
    return healthy;
  }

  Future<bool> _enableDesktopTun(ProxyMode mode) async {
    if (_nativeTunNeedsCleanup) {
      _lastTunError ??= 'Stop the previous tunnel before starting another one';
      return false;
    }
    return _acceptDesktopTunStatus(
      await rust_api.enableTunModeWithMode(mode: mode.name),
      appliedMode: mode,
    );
  }

  Future<bool> _disableDesktopTun() async {
    final status = await rust_api.disableTunMode();
    _acceptDesktopTunStatus(status);
    if (status.enabled || status.error != null) return false;

    // Unix TUN restores the mode saved at startup. Keep the current routing
    // selection working for the local listeners after capture ends.
    final mode = _runtimeModeValue(_currentProxyMode);
    if (!Platform.isWindows && await rust_api.getProxyMode() != mode) {
      await rust_api.setProxyMode(mode: mode);
    }
    return true;
  }

  /// Set Windows proxy mode at runtime
  /// mode: ProxyMode.rule, ProxyMode.global, or ProxyMode.direct
  Future<bool> setWindowsProxyMode(ProxyMode mode) async {
    if (!Platform.isWindows) return false;
    try {
      final result = await rust_api.setWindowsProxyMode(mode: mode.name);
      if (result) {
        _publish(mode: mode);
        debugPrint('Windows proxy mode set to ${mode.name}');
      }
      return result;
    } catch (e) {
      debugPrint('Failed to set Windows proxy mode: $e');
      return false;
    }
  }

  /// Get current Windows proxy mode
  Future<String> getWindowsProxyMode() async {
    if (!Platform.isWindows) return _currentProxyMode.name;
    try {
      return await rust_api.getWindowsProxyModeStr();
    } catch (e) {
      return _currentProxyMode.name;
    }
  }

  /// Windows TUN counters as `(packetsReceived, packetsSent, bytesReceived,
  /// bytesSent, tcpConnections, udpSessions)`.
  Future<(int, int, int, int, int, int)> getWindowsTunStats() async {
    if (!Platform.isWindows) return (0, 0, 0, 0, 0, 0);
    try {
      final stats = await rust_api.getWindowsTunStats();
      return (
        stats.$1.toInt(),
        stats.$2.toInt(),
        stats.$3.toInt(),
        stats.$4.toInt(),
        stats.$5.toInt(),
        stats.$6.toInt(),
      );
    } catch (e) {
      debugPrint('Failed to get Windows TUN stats: $e');
      return (0, 0, 0, 0, 0, 0);
    }
  }

  /// Enable Windows TUN mode with specific proxy mode
  Future<bool> enableWindowsTunWithMode(ProxyMode mode) async {
    if (!Platform.isWindows) return false;
    return enableTunMode(mode: mode);
  }

  Future<bool> _configuredAllowLan() async =>
      (await StorageService.instance.getGeneralSettings()).allowLan;

  Future<bool> _enableAndroidVpn({
    ProxyMode mode = ProxyMode.rule,
    bool allowLan = true,
    bool protectDns = false,
    bool interceptDns = true,
  }) async {
    _lastTunError = null;
    if ((_tunModeEnabled || vpnFd >= 0) && !await _disableAndroidVpn()) {
      _lastTunError = 'Could not stop the previous VPN';
      return false;
    }
    // Android retries establish() only after consent. A user cancellation must
    // finish this request without opening another permission dialog.
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'startVpn',
        {
          'mode': mode.name,
          'allowLan': allowLan,
          'protectDns': protectDns,
          'interceptDns': protectDns || interceptDns,
        },
      );
      if (result case {'success': false, 'cancelled': true}) return false;
      final fd = result?['fd'];
      final session = result?['session'];
      if (result?['success'] != true ||
          fd is! int ||
          fd < 0 ||
          session is! int ||
          session <= 0) {
        _lastTunError =
            result?['error']?.toString() ??
            'Android returned no usable VPN descriptor';
        return false;
      }
      // Only the service holding this session can start or roll back its JNI
      // worker. A late Flutter response may refer to an already recycled fd.
      if (await _channel.invokeMethod<bool>('confirmVpnStarted', {
            'fd': fd,
            'session': session,
          }) !=
          true) {
        _lastTunError = 'Cannot confirm the running Android VPN session';
        return false;
      }
      if (!_androidVpn.accept(session, fd)) {
        _lastTunError = 'VPN session changed during startup';
        return false;
      }
      _publish(tunEnabled: true, mode: mode);
      return true;
    } on PlatformException catch (error) {
      _lastTunError = '${error.code}: ${error.message ?? 'VPN request failed'}';
      return false;
    } catch (error) {
      _lastTunError = error.toString();
      return false;
    }
  }

  Future<bool> _disableAndroidVpn({bool stopProxy = false}) async {
    try {
      // The service joins the Rust packet worker via JNI before closing its fd.
      final session = _androidVpn.session;
      if (await _channel.invokeMethod<bool>('stopVpn', {
            'session': session,
            'stopProxy': stopProxy,
          }) !=
          true) {
        _lastTunError ??= 'Android did not confirm VPN shutdown';
        return false;
      }
      if (!_androidVpn.accept(session, -1)) return false;
      _publish(tunEnabled: false);
      return true;
    } catch (e) {
      _lastTunError ??= e.toString();
      debugPrint('_disableAndroidVpn: $e');
      return false;
    }
  }

  /// The reason the last TUN switch attempt reported failure, or `null` when
  /// the last attempt succeeded. The network screen shows it instead of a
  /// generic "failed", because "restart as administrator" is actionable and
  /// "could not be started" is not.
  String? get lastTunError => _lastTunError;
  String? _lastTunError;

  OhosVpnClient? _ohosClient;
  OhosVpnClient? get ohosClient => _ohosClient;
  Future<OhosVpnSnapshot?>? _pendingSnapshot;

  Future<OhosVpnSnapshot?> sampleOhosVpn() => _pendingSnapshot ??= _modeChanges
      .run(() async {
        final previous = _ohosClient;
        final result = await _ohosChannel.invokeMapMethod<Object?, Object?>(
          'vpnSnapshot',
        );
        if (!identical(previous, _ohosClient)) {
          throw StateError('VPN session changed while sampling');
        }
        final snapshot = result == null ? null : OhosVpnSnapshot.decode(result);
        if (snapshot == null) {
          _ohosClient = null;
        } else if (previous?.session != snapshot.session) {
          _ohosClient = OhosVpnClient(_ohosChannel, snapshot.session);
        }
        _publish(
          tunEnabled: snapshot != null,
          mode: snapshot == null
              ? null
              : ProxyMode.values.byName(snapshot.mode),
        );
        if (previous != null && snapshot == null) {
          onVpnStatusChanged?.call(false);
        }
        return snapshot;
      })
      .whenComplete(() {
        _pendingSnapshot = null;
      });

  String? _ohosProfileId;
  String? _ohosConfigPath;
  String? _ohosGeoipPath;
  String? _ohosLogPath;

  /// Records the paths the HarmonyOS extension reads when it runs the engine.
  ///
  /// The extension lives in its own process — only the sandbox is shared — so
  /// the generated config, the unpacked GeoIP database and the engine log
  /// reach it as paths carried in the start request, not as objects in memory.
  void prepareOhosEngine({
    required String configPath,
    required String? profileId,
    String? geoipPath,
    String? logPath,
  }) {
    _ohosProfileId = profileId;
    _ohosConfigPath = configPath;
    _ohosGeoipPath = geoipPath;
    _ohosLogPath = logPath;
  }

  bool? _processElevated;
  bool get windowsElevationRequired => _processElevated == false;

  /// Whether this process holds an elevated (administrator) token.
  ///
  /// A successful read is valid for the lifetime of this process.
  Future<bool> isProcessElevated() async {
    if (!Platform.isWindows) return false;
    final cached = _processElevated;
    if (cached != null) return cached;
    try {
      _processElevated = await _windowsProxy.channel.invokeMethod<bool>(
        'isElevated',
      );
      return _processElevated ?? false;
    } catch (e) {
      debugPrint('Failed to read the elevation state: $e');
      return false;
    }
  }

  /// Relaunch the app with an elevated token so the user can retry the TUN
  /// switch.
  ///
  /// Returns false when the launch was refused (a declined UAC prompt or a
  /// policy block); the caller reports that rather than pretending a new
  /// instance is coming up.
  Future<bool> relaunchAsAdministrator() async {
    if (!Platform.isWindows) return false;
    return await _windowsProxy.channel.invokeMethod<bool>('relaunchElevated') ??
        false;
  }

  Future<bool> _enableOhosVpn({ProxyMode mode = ProxyMode.rule}) async {
    try {
      debugPrint('_enableOhosVpn: Starting with mode=$mode');

      _lastTunError = null;
      if (_tunModeEnabled || _ohosClient != null) {
        _lastTunError = 'A HarmonyOS VPN session is already active';
        return false;
      }

      final configPath = _ohosConfigPath;
      if (configPath == null) {
        _lastTunError = 'No engine profile was staged for the HarmonyOS VPN';
        return false;
      }
      final result = await _ohosChannel.invokeMethod<Map<Object?, Object?>>(
        'startVpn',
        {
          'mode': mode.name,
          'configPath': configPath,
          'profileId': ?_ohosProfileId,
          if (_ohosGeoipPath != null) 'geoipPath': _ohosGeoipPath,
          if (_ohosLogPath != null) 'logPath': _ohosLogPath,
        },
      );
      final session = result?['session'];
      if (result?['success'] != true || session is! String || session.isEmpty) {
        _lastTunError =
            result?['error']?.toString() ??
            'HarmonyOS did not confirm a VPN session';
        return false;
      }
      _ohosClient = OhosVpnClient(_ohosChannel, session);
      _publish(tunEnabled: true, mode: mode);
      debugPrint('_enableOhosVpn: VPN enabled successfully');
      return true;
    } on PlatformException catch (e) {
      _lastTunError = e.message;
      debugPrint('_enableOhosVpn: ${e.code}: ${e.message}');
      return false;
    }
  }

  Future<bool> stopOhosSession(String session) => _modeChanges.run(() async {
    if (_ohosClient?.session != session) return false;
    return _disableOhosVpn();
  });

  Future<bool> _disableOhosVpn() async {
    try {
      final client = _ohosClient;
      if (client == null) return !_tunModeEnabled;
      final result = await _ohosChannel.invokeMethod<Map<Object?, Object?>>(
        'stopVpn',
        {'session': client.session},
      );
      if (result?['success'] != true) {
        _lastTunError =
            result?['error']?.toString() ??
            'HarmonyOS did not confirm VPN shutdown';
        return false;
      }
      if (!identical(client, _ohosClient)) return _ohosClient == null;
      _ohosClient = null;
      _publish(tunEnabled: false);
      return true;
    } on PlatformException catch (e) {
      _lastTunError =
          '${e.code}: ${e.message ?? 'VPN shutdown request failed'}';
      debugPrint('OHOS VPN disable error: ${e.message}');
      return false;
    }
  }

  Future<bool> setOhosProxyMode(ProxyMode mode) async {
    final client = _ohosClient;
    if (client == null) return false;
    try {
      if (!await client.setMode(mode.name) || !identical(client, _ohosClient)) {
        return false;
      }
      _publish(mode: mode);
      return true;
    } catch (e) {
      debugPrint('Failed to set OHOS proxy mode: $e');
      return false;
    }
  }

  /// Notifies the tunnel owner after the shared router accepts a mode.
  /// Capturing traffic remains independent from routing new connections.
  Future<bool> _notifyTunnelMode(ProxyMode mode) async {
    if (Platform.isAndroid) {
      // Corduit's setProxyMode already updates both the router and netstack.
      return await _channel.invokeMethod<bool>('setProxyMode', {
            'mode': mode.name,
          }) ==
          true;
    }
    if (PlatformUtils.isOHOS) {
      return setOhosProxyMode(mode);
    }
    if (Platform.isWindows) {
      return setWindowsProxyMode(mode);
    }
    _publish(mode: mode);
    return true;
  }

  /// Points every macOS network service at the local mixed port.
  ///
  /// The bypass list is part of the platform's proxy configuration here too,
  /// and the previous lists are snapshotted first for the same reason they are
  /// on Windows.
  Future<bool> _enableMacOSSystemProxy(
    String host,
    int port,
    List<String> bypass,
  ) async {
    try {
      final services = await _macOSNetworkServices();
      if (services.isEmpty) {
        throw StateError('macOS has no enabled network service to configure');
      }
      final entries = expandBypassForGlobMatching(bypass);
      final previous = <String, List<String>>{};
      final changes = <(String, String)>[];
      for (final service in services) {
        final domains = await _macOSBypassDomains(service);
        if (domains == null) {
          throw StateError('Cannot read proxy bypass domains on $service');
        }
        previous[service] = domains;
        for (final kind in _macOSProxyKinds) {
          final setting = await _macOSReadProxy(kind, service);
          if (setting.enabled &&
              (!_sameProxyHost(setting.host, host) ||
                  setting.port != port ||
                  setting.authenticated)) {
            throw StateError('A different macOS proxy is enabled on $service');
          }
          // networksetup cannot read back the password of an authenticated proxy.
          if (setting.authenticated) {
            throw StateError(
              'An authenticated macOS proxy is configured on $service',
            );
          }
          if (!setting.enabled) changes.add((service, kind));
        }
      }
      await _snapshotMacOSBypassDomains(host, port, previous, entries);
      final written = <(String, String)>[];
      final bypassWritten = <String>[];
      try {
        for (final (service, kind) in changes) {
          written.add((service, kind));
          if (!await _macOSProxyCommand([
            '-set$kind',
            service,
            host,
            '$port',
          ])) {
            throw StateError('Cannot set $kind on $service');
          }
          final setting = await _macOSReadProxy(kind, service);
          if (!setting.enabled ||
              !_sameProxyHost(setting.host, host) ||
              setting.port != port) {
            throw StateError('macOS did not retain $kind on $service');
          }
        }
        for (final service in services) {
          if (listEquals(previous[service], entries)) continue;
          bypassWritten.add(service);
          if (!await _macOSSetBypassDomains(service, entries) ||
              !listEquals(await _macOSBypassDomains(service), entries)) {
            throw StateError(
              'macOS did not retain proxy bypass domains on $service',
            );
          }
        }
      } catch (error) {
        var restored = true;
        for (final service in bypassWritten.reversed) {
          restored =
              await _macOSSetBypassDomains(service, previous[service]!) &&
              restored;
        }
        for (final (service, kind) in written.reversed) {
          final live = await _macOSReadProxy(kind, service);
          if (live.enabled &&
              _sameProxyHost(live.host, host) &&
              live.port == port) {
            restored =
                await _macOSProxyCommand([
                  '-set${kind}state',
                  service,
                  'off',
                ]) &&
                restored;
          }
        }
        if (!restored) {
          throw StateError('$error. macOS proxy cleanup requires retry');
        }
        rethrow;
      }
      _publish(systemProxy: true);
      return true;
    } catch (e) {
      lastSystemProxyError = e.toString();
      debugPrint('macOS proxy error: $e');
      return false;
    }
  }

  static const _macOSProxyKinds = [
    'webproxy',
    'securewebproxy',
    'socksfirewallproxy',
  ];

  Future<({bool enabled, bool authenticated, String? host, int? port})>
  _macOSReadProxy(String kind, String service) async {
    final result = await _runNetworkSetup(['-get$kind', service]);
    if (result.exitCode != 0) throw StateError('Cannot read $kind on $service');
    final fields = <String, String>{};
    for (final line in result.stdout.toString().split('\n')) {
      final separator = line.indexOf(':');
      if (separator < 0) continue;
      fields[line.substring(0, separator).trim()] = line
          .substring(separator + 1)
          .trim();
    }
    final enabled = fields['Enabled'];
    if (enabled != 'Yes' && enabled != 'No') {
      throw FormatException(
        'macOS returned an invalid $kind state on $service',
      );
    }
    return (
      enabled: enabled == 'Yes',
      authenticated: fields['Authenticated Proxy Enabled'] == '1',
      host: fields['Server'],
      port: int.tryParse(fields['Port'] ?? ''),
    );
  }

  Future<void> _disableMacOSSystemProxy() async {
    final file = await _macOSProxySnapshotFile();
    if (!await file.exists()) return;
    final saved = jsonDecode(await file.readAsString());
    if (saved case {
      'host': final String host,
      'port': final int port,
      'services': final Map services,
      'bypass': final List bypass,
    }) {
      final available = await _macOSNetworkServices(includeDisabled: true);
      for (final entry in services.entries) {
        final service = entry.key as String;
        if (!available.contains(service)) continue;
        final original = (entry.value as List).cast<String>();
        final owned = <String>[];
        var changedByOtherClient = false;
        for (final kind in _macOSProxyKinds) {
          final live = await _macOSReadProxy(kind, service);
          if (!live.enabled) continue;
          if (_sameProxyHost(live.host, host) &&
              live.port == port &&
              !live.authenticated) {
            owned.add(kind);
          } else {
            changedByOtherClient = true;
          }
        }
        if (!changedByOtherClient) {
          final domains = await _macOSBypassDomains(service);
          if (domains == null) {
            throw StateError('Cannot read proxy bypass domains on $service');
          }
          final prior = (saved['prior'] as Map?)?[service] as List?;
          if ((listEquals(domains, bypass.cast<String>()) ||
                  (prior != null &&
                      listEquals(domains, prior.cast<String>()))) &&
              !listEquals(domains, original)) {
            if (!await _macOSSetBypassDomains(service, original) ||
                !listEquals(await _macOSBypassDomains(service), original)) {
              throw StateError(
                'Cannot restore proxy bypass domains on $service',
              );
            }
          }
        }
        for (final kind in owned) {
          if (!await _macOSProxyCommand(['-set${kind}state', service, 'off']) ||
              (await _macOSReadProxy(kind, service)).enabled) {
            throw StateError('Cannot disable $kind on $service');
          }
        }
      }
      await file.delete();
    }
  }

  Future<bool> _macOSProxyIsManaged() async {
    final file = await _macOSProxySnapshotFile();
    if (!await file.exists()) return false;
    final saved = jsonDecode(await file.readAsString());
    if (saved case {
      'host': final String host,
      'port': final int port,
      'services': final Map services,
    }) {
      final activeServices = await _macOSNetworkServices();
      for (final service in activeServices.where(services.containsKey)) {
        for (final kind in _macOSProxyKinds) {
          final live = await _macOSReadProxy(kind, service);
          if (live.enabled &&
              !live.authenticated &&
              _sameProxyHost(live.host, host) &&
              live.port == port) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Writes a bypass list onto [service].
  ///
  /// `networksetup` accepts `Empty` in place of a domain list to clear it.
  Future<bool> _macOSSetBypassDomains(String service, List<String> domains) {
    return _macOSProxyCommand([
      '-setproxybypassdomains',
      service,
      ...domains.isEmpty ? const ['Empty'] : domains,
    ]);
  }

  /// The bypass domains [service] currently has. `null` when the tool could
  /// not be asked, which is different from "none configured".
  Future<List<String>?> _macOSBypassDomains(String service) async {
    final result = await _runNetworkSetup(['-getproxybypassdomains', service]);
    if (result.exitCode != 0) return null;

    final domains = <String>[];
    for (final line in result.stdout.toString().split('\n')) {
      final entry = line.trim();
      if (entry.isEmpty ||
          entry.endsWith(':') ||
          entry.toLowerCase().contains('bypass domains')) {
        continue;
      }
      domains.add(entry);
    }
    return domains;
  }

  Future<File> _macOSProxySnapshotFile() async {
    final support = await getApplicationSupportDirectory();
    return File(
      '${support.path}${Platform.pathSeparator}macos-proxy-snapshot.json',
    );
  }

  /// Records the bypass lists before this app changes them. An existing
  /// snapshot is kept, so a second enable cannot overwrite the user's original
  /// lists with values this app wrote earlier.
  Future<void> _snapshotMacOSBypassDomains(
    String host,
    int port,
    Map<String, List<String>> originals,
    List<String> bypass,
  ) async {
    final file = await _macOSProxySnapshotFile();
    var services = <String, Object?>{...originals};
    if (await file.exists()) {
      final saved = jsonDecode(await file.readAsString());
      if (saved case {
        'host': final String savedHost,
        'port': final int savedPort,
        'services': final Map savedServices,
      }) {
        if (!_sameProxyHost(savedHost, host) || savedPort != port) {
          throw StateError(
            'Stop the previous macOS system proxy before changing endpoints',
          );
        }
        services = {...originals, ...Map<String, Object?>.from(savedServices)};
      }
    }

    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'host': host,
        'port': port,
        'services': services,
        'bypass': bypass,
        'prior': originals,
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }

  Future<List<String>> _macOSNetworkServices({
    bool includeDisabled = false,
  }) async {
    final result = await _runNetworkSetup(['-listallnetworkservices']);
    if (result.exitCode != 0) {
      throw StateError('Cannot list macOS network services: ${result.stderr}');
    }
    return result.stdout
        .toString()
        .split('\n')
        .map((line) => line.trim())
        .where(
          (line) =>
              line.isNotEmpty &&
              (includeDisabled || !line.startsWith('*')) &&
              !line.startsWith('An asterisk (*)'),
        )
        .map(
          (line) => line.startsWith('*') ? line.substring(1).trimLeft() : line,
        )
        .toList(growable: false);
  }

  Future<bool> _macOSProxyCommand(List<String> arguments) async {
    final result = await _runNetworkSetup(arguments);
    if (result.exitCode != 0) {
      debugPrint('networksetup ${arguments.first} failed: ${result.stderr}');
      return false;
    }
    return true;
  }

  Future<ProcessResult> _runNetworkSetup(List<String> arguments) => Process.run(
    '/usr/sbin/networksetup',
    arguments,
    environment: const {'LC_ALL': 'C'},
  );

  static bool _sameProxyHost(String? configured, String expected) {
    if (configured == null) return false;
    if (configured.toLowerCase() == expected.toLowerCase()) return true;
    final address = InternetAddress.tryParse(configured);
    return address != null && address == InternetAddress.tryParse(expected);
  }

  /// Reads the platform's own system-proxy state, so the UI can reflect what
  /// is actually configured rather than what this process once believed.
  ///
  /// Every platform answers this from its own configuration — Windows from
  /// WinINET, macOS from each network service, Linux from GNOME — because the
  /// state outlives this process: a restart, or a change made in the system's
  /// own settings, must show up as what it is.
  Future<bool> checkSystemProxyStatus() async {
    try {
      final bool enabled;
      if (Platform.isWindows) {
        enabled = await _readWindowsProxyEnabled();
      } else if (Platform.isMacOS) {
        enabled = await _macOSProxyChanges.run(_macOSProxyIsManaged);
      } else if (Platform.isLinux) {
        enabled = await _gnomeProxy.enabled();
      } else {
        return _systemProxyEnabled;
      }
      _publish(systemProxy: enabled);
      return enabled;
    } catch (e) {
      debugPrint('Failed to read system proxy state: $e');
      return false;
    }
  }

  Future<bool> checkTunModeStatus() async {
    try {
      if (Platform.isAndroid) {
        return await _modeChanges.run(() async {
          final snapshot = await _vpnStatus();
          if (_androidVpn.accept(snapshot.session, snapshot.fd)) {
            _publish(tunEnabled: vpnFd >= 0);
          }
          return _tunModeEnabled;
        });
      }
      if (PlatformUtils.isOHOS) {
        return await sampleOhosVpn() != null;
      }
      if (PlatformUtils.isDesktop) {
        return await _modeChanges.run(() async {
          return _acceptDesktopTunStatus(await rust_api.getTunStatus());
        });
      }
      return false;
    } catch (e) {
      debugPrint('Failed to check TUN status: $e');
      return (Platform.isAndroid || PlatformUtils.isOHOS) && _tunModeEnabled;
    }
  }

  // ==================== Bypass list dialects ====================

  /// The most wildcard patterns one IPv4 block may be expanded into.
  ///
  /// A private range needs a handful (`172.16.0.0/12` needs sixteen); anything
  /// that would need more is user input the write path cannot serve, and it is
  /// reported instead of being written as a pattern that matches the wrong
  /// addresses.
  static const int _maxBypassExpansion = 64;

  static final RegExp _ipv4Block = RegExp(
    r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})/(\d{1,2})$',
  );

  /// Renders the canonical bypass list for platforms whose proxy setting
  /// matches entries as plain strings.
  ///
  /// WinINET and `networksetup` have no notion of a CIDR block: written
  /// verbatim, `192.168.0.0/16` is a string that matches nothing, which is
  /// exactly how the private ranges end up tunnelled even though they are
  /// configured. Host names, `*.suffix` patterns and literals like `::1` pass
  /// through untouched; a block becomes the wildcard patterns covering the
  /// same addresses.
  static List<String> expandBypassForGlobMatching(
    List<String> canonical, {
    bool winInet = false,
  }) {
    final expanded = <String>[];
    for (final rawEntry in canonical) {
      final entry = rawEntry.trim();
      if (entry.isEmpty) continue;

      // WinINet rejects unbracketed IPv6 with ERROR_INVALID_PARAMETER. Its
      // wildcard matcher treats '?' literally. Keep names like fc.net proxied.
      final prefixes = switch (entry.toLowerCase()) {
        'fc00::/7' => const ['fc', 'fd'],
        'fe80::/10' => const ['fe8', 'fe9', 'fea', 'feb'],
        'ff00::/8' => const ['ff'],
        _ => null,
      };
      if (prefixes != null) {
        for (final prefix in prefixes) {
          _addUnique(
            expanded,
            winInet ? '[$prefix*]' : '${prefix.padRight(4, '?')}:*',
          );
        }
        continue;
      }
      if (winInet && entry.contains(':') && !entry.startsWith('[')) {
        if (InternetAddress.tryParse(entry)?.type == InternetAddressType.IPv6) {
          _addUnique(expanded, '[$entry]');
          continue;
        }
        if (entry.contains('/') && entry.split(':').length > 2) {
          // Other CIDR sizes cannot be represented as WinINet host globs.
          continue;
        }
      }

      final match = _ipv4Block.firstMatch(entry);
      if (match == null) {
        _addUnique(expanded, entry);
        continue;
      }

      final octets = [
        for (var index = 1; index <= 4; index++) int.parse(match.group(index)!),
      ];
      final prefix = int.parse(match.group(5)!);
      if (octets.any((octet) => octet > 255) || prefix > 32) {
        // Not a block after all; take the entry at face value.
        _addUnique(expanded, entry);
        continue;
      }

      final patterns = _ipv4BlockPatterns(octets, prefix);
      if (patterns == null) {
        debugPrint(
          'Bypass entry "$entry" has no wildcard equivalent and was not '
          'applied to the platform proxy',
        );
        continue;
      }
      for (final pattern in patterns) {
        _addUnique(expanded, pattern);
      }
    }
    return expanded;
  }

  /// The wildcard patterns covering exactly the addresses of one IPv4 block,
  /// or `null` when no exact cover exists.
  ///
  /// `10.0.0.0/8` and `192.168.0.0/16` fall on octet boundaries and become
  /// `10.*` and `192.168.*`. `172.16.0.0/12` straddles one: the addresses run
  /// from 172.16.0.0 to 172.31.255.255, which is exactly sixteen patterns of
  /// the form `172.<16..31>.*`.
  static List<String>? _ipv4BlockPatterns(List<int> octets, int prefix) {
    if (prefix == 32) return [octets.join('.')];
    if (prefix < 8 || prefix > 31) return null;

    final fixedOctets = prefix ~/ 8;
    final fixed = octets.take(fixedOctets).join('.');
    if (prefix % 8 == 0) return ['$fixed.*'];

    final count = 1 << (8 * (fixedOctets + 1) - prefix);
    if (count > _maxBypassExpansion) return null;
    final base = octets[fixedOctets] & ~(count - 1);
    final moreOctetsFollow = fixedOctets + 1 < octets.length;
    return [
      for (var value = base; value < base + count; value++)
        moreOctetsFollow ? '$fixed.$value.*' : '$fixed.$value',
    ];
  }

  static void _addUnique(List<String> entries, String entry) {
    if (!entries.contains(entry)) entries.add(entry);
  }

  static List<String> _uniquePreservingOrder(List<String> entries) {
    final unique = <String>[];
    for (final entry in entries) {
      _addUnique(unique, entry);
    }
    return unique;
  }

  static bool proxyEnableIsOn(String? raw) {
    final text = (raw ?? '').trim().toLowerCase();
    if (text.isEmpty) return false;
    if (text.startsWith('0x')) {
      return int.tryParse(text.substring(2), radix: 16) == 1;
    }
    return int.tryParse(text) == 1;
  }

  Future<bool> _readWindowsProxyEnabled() => _windowsProxy.isManaged();
}
