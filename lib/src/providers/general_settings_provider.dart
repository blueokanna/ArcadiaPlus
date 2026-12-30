import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/sniffer_settings.dart';
import 'package:arcadiaplus/src/services/speed_test_endpoint.dart';

class GeneralSettingsProvider extends ChangeNotifier {
  final _storage = StorageService.instance;
  final _defaults = GeneralSettings();
  GeneralSettings get _settings => _storage.generalSettings.value ?? _defaults;
  bool _isLoading = true;
  bool _disposed = false;

  GeneralSettings get settings => _settings;
  bool get isLoading => _isLoading;

  // Convenience getters
  int get tcpKeepAliveInterval => _settings.tcpKeepAliveInterval;
  String get speedTestUrl => _settings.speedTestUrl;
  String get networkSpeedServer => _settings.networkSpeedServer;
  int get httpPort => _settings.httpPort;
  int get socksPort => _settings.socksPort;
  int get mixedPort => _settings.mixedPort;
  bool get ipv6 => _settings.ipv6;
  bool get allowLan => _settings.allowLan;
  bool get unifiedDelay => _settings.unifiedDelay;
  bool get appendSystemDns => _settings.appendSystemDns;
  bool get findProcess => _settings.findProcess;
  bool get tcpConcurrent => _settings.tcpConcurrent;
  String get bindAddress => _settings.bindAddress;
  String get mode => _settings.mode;
  String get logLevel => _settings.logLevel;
  String? get externalController => _settings.externalController;
  String? get externalUi => _settings.externalUi;
  String? get secret => _settings.secret;
  bool get hapticFeedbackEnabled => _settings.hapticFeedbackEnabled;

  GeneralSettingsProvider() {
    _storage.generalSettings.addListener(notifyListeners);
    _loadSettings();
  }

  @override
  void dispose() {
    _disposed = true;
    _storage.generalSettings.removeListener(notifyListeners);
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      await _storage.getGeneralSettings();
    } catch (e) {
      debugPrint('Failed to load general settings: $e');
    } finally {
      _isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setTcpKeepAliveInterval(int value) => _storage
      .updateGeneralSettings((s) => s.copyWith(tcpKeepAliveInterval: value));

  Future<void> setSpeedTestUrl(String value) async {
    final url = GeneralSettings.checkedSpeedTestUrl(value);
    await _storage.updateGeneralSettings((s) => s.copyWith(speedTestUrl: url));
  }

  Future<void> setNetworkSpeedServer(String value) async {
    final url = SpeedTestEndpoint.customServer(value)?.url ?? '';
    await _storage.updateGeneralSettings(
      (s) => s.copyWith(networkSpeedServer: url),
    );
  }

  Future<void> setHttpPort(int value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(httpPort: value));

  Future<void> setSocksPort(int value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(socksPort: value));

  Future<void> setMixedPort(int value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(mixedPort: value));

  static String _bindAddress(bool allowLan, bool ipv6) =>
      allowLan ? (ipv6 ? '::' : '0.0.0.0') : (ipv6 ? '::1' : '127.0.0.1');

  Future<void> setIpv6(bool value) => _storage.updateGeneralSettings(
    (s) =>
        s.copyWith(ipv6: value, bindAddress: _bindAddress(s.allowLan, value)),
  );

  Future<void> setAllowLan(bool value) => _storage.updateGeneralSettings(
    (s) =>
        s.copyWith(allowLan: value, bindAddress: _bindAddress(value, s.ipv6)),
  );

  Future<void> setUnifiedDelay(bool value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(unifiedDelay: value));

  Future<void> setAppendSystemDns(bool value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(appendSystemDns: value));

  Future<void> setFindProcess(bool value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(findProcess: value));

  Future<void> setTcpConcurrent(bool value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(tcpConcurrent: value));

  Future<void> setSniffer(SnifferSettings value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(sniffer: value));

  Future<void> setBindAddress(String value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(bindAddress: value));

  Future<void> setLogLevel(String value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(logLevel: value));

  Future<void> setExternalController(String? value) => _storage
      .updateGeneralSettings((s) => s.copyWith(externalController: value));

  Future<void> setExternalUi(String? value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(externalUi: value));

  Future<void> setSecret(String? value) =>
      _storage.updateGeneralSettings((s) => s.copyWith(secret: value));

  Future<void> setHapticFeedbackEnabled(bool value) => _storage
      .updateGeneralSettings((s) => s.copyWith(hapticFeedbackEnabled: value));
}
