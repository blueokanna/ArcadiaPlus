import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

// Only the loopback probe should bypass the widget test binding's HTTP stub.
class _LoopbackHttp extends HttpOverrides {}

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences({int? mixedPort, int? httpPort, int? socksPort})
    : super.withData({
        'flutter.generalSettings': jsonEncode({
          'mode': 'rule',
          'mixedPort': ?mixedPort,
          'httpPort': ?httpPort,
          'socksPort': ?socksPort,
          'appendSystemDns': false,
        }),
        'flutter.autoSystemProxy': false,
      });
  bool rejectNextWrite = false;
  Future<bool> Function()? pendingDnsWrite;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == 'flutter.dnsSettings' && pendingDnsWrite != null) {
      final write = pendingDnsWrite!;
      pendingDnsWrite = null;
      return write();
    }
    if (rejectNextWrite) {
      rejectNextWrite = false;
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final storage = StorageService.instance;
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('arcadia-mode-');
    addTearDown(() => directory.delete(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    SharedPreferences.resetStatic();
  });
  test(
    'disposing a replaced app state keeps the current VPN listener',
    () async {
      SharedPreferencesStorePlatform.instance = _Preferences();
      await storage.init();
      final platform = PlatformProxyService.instance;
      final previous = AppStateProvider();
      final previousCallback = platform.onVpnStatusChanged;
      final current = AppStateProvider();
      final currentCallback = platform.onVpnStatusChanged;
      try {
        expect(currentCallback, isNotNull);
        expect(currentCallback, isNot(previousCallback));
        previous.dispose();
        expect(platform.onVpnStatusChanged, same(currentCallback));
        await previous.refreshConnections();
      } finally {
        current.dispose();
      }
      expect(platform.onVpnStatusChanged, isNull);
    },
  );

  test(
    'mode and concurrent settings edits survive a fresh preference load',
    () async {
      final backend = _Preferences();
      SharedPreferencesStorePlatform.instance = backend;
      await storage.init();
      final first = AppStateProvider();
      final settings = GeneralSettingsProvider();
      expect(await first.setProxyMode(ProxyMode.global), isTrue);
      expect(settings.mode, 'global');
      await Future.wait([
        settings.setMixedPort(18080),
        settings.setLogLevel('warn'),
      ]);
      backend.rejectNextWrite = true;
      expect(await first.setProxyMode(ProxyMode.rule), isFalse);
      expect(first.proxyMode, ProxyMode.global);
      expect(settings.mode, 'global');
      expect(
        jsonDecode(
          (await SharedPreferences.getInstance()).getString('generalSettings')!,
        )['mode'],
        'global',
      );
      settings.dispose();
      first.dispose();

      SharedPreferences.resetStatic();
      await storage.init();
      final restarted = AppStateProvider();
      addTearDown(restarted.dispose);
      await restarted.prepareEngine();
      expect(restarted.proxyMode, ProxyMode.global);
      final saved = await storage.getGeneralSettings();
      expect(
        (saved.mode, saved.mixedPort, saved.logLevel),
        ('global', 18080, 'warn'),
      );
    },
  );

  test(
    'the domain filter persists and a rejected write keeps the last policy',
    () async {
      final backend = _Preferences();
      SharedPreferencesStorePlatform.instance = backend;
      await storage.init();
      final app = AppStateProvider();
      addTearDown(app.dispose);
      final filter = DomainFilterSettings(
        enabled: true,
        patterns: ['Example.COM.', '*.ads.example'],
      );
      await app.setDomainFilter(filter);
      backend.rejectNextWrite = true;
      await expectLater(
        app.setDomainFilter(filter.copyWith(enabled: false)),
        throwsStateError,
      );
      expect(app.domainFilter.enabled, isTrue);
      final proxySettings = await storage.getNetworkSettings();
      await storage.saveNetworkSettings(
        proxySettings.copyWith(bypassDomains: ['example.com']),
      );
      SharedPreferences.resetStatic();
      await storage.init();
      final saved = storage.getDomainFilterSettings();
      expect(saved.enabled, isTrue);
      expect(saved.patterns, ['example.com', '*.ads.example']);
      expect((await storage.getNetworkSettings()).bypassDomains, [
        'example.com',
      ]);
    },
  );

  test(
    'a rejected DNS change cannot disable encryption for the next start',
    () async {
      final backend = _Preferences();
      SharedPreferencesStorePlatform.instance = backend;
      await storage.init();
      await storage.saveDnsSettings(DnsSettings(requireEncryptedDns: true));
      final editor = DnsSettingsProvider();
      addTearDown(editor.dispose);
      await editor.waitUntilSaved();
      final started = Completer<void>();
      final result = Completer<bool>();
      backend.pendingDnsWrite = () {
        started.complete();
        return result.future;
      };
      final saving = editor.setRequireEncryptedDns(false);
      await started.future;
      final concurrentRead = storage.getDnsSettings();
      result.complete(false);
      await saving;
      expect(await editor.waitUntilSaved(), isFalse);
      expect(editor.requireEncryptedDns, isTrue);
      expect((await concurrentRead).requireEncryptedDns, isTrue);
      expect((await storage.getDnsSettings()).requireEncryptedDns, isTrue);
      SharedPreferences.resetStatic();
      await storage.init();
      expect((await storage.getDnsSettings()).requireEncryptedDns, isTrue);
    },
  );

  test('failing a DNS defaults migration preserves the saved policy', () async {
    final backend = _Preferences();
    SharedPreferencesStorePlatform.instance = backend;
    await storage.init();
    final original = DnsSettings(
      requireEncryptedDns: true,
      nameservers: const ['https://dns.example/dns-query'],
      nameserversRevision: 1,
    );
    await storage.saveDnsSettings(original);
    backend.rejectNextWrite = true;
    final settings = await storage.getDnsSettings();
    expect(settings.requireEncryptedDns, isTrue);
    expect(settings.nameservers, original.nameservers);
    final retried = await storage.getDnsSettings();
    expect(retried.nameserversRevision, DnsSettings.nameserverDefaultsRevision);
    expect(retried.requireEncryptedDns, isTrue);
  });

  test(
    'a rejected live mode write restores the native route and the next listener',
    () async {
      final loopback = InternetAddress.loopbackIPv4;
      final origin = await HttpServer.bind(loopback, 0);
      addTearDown(() => origin.close(force: true));
      origin.listen((request) {
        expect(
          request.headers.value(HttpHeaders.proxyAuthorizationHeader),
          isNull,
        );
        request.response.persistentConnection = false;
        request.response.contentLength = 'local-origin'.length;
        request.response.write('local-origin');
        request.response.close();
      });
      final ports = <int>[];
      final reservations = <ServerSocket>[];
      try {
        for (var i = 0; i < 4; i++) {
          final listener = await ServerSocket.bind(loopback, 0);
          reservations.add(listener);
          ports.add(listener.port);
        }
      } finally {
        await Future.wait(reservations.map((s) => s.close()));
      }
      final [initialPort, editedPort, httpPort, socksPort] = ports;
      final backend = _Preferences(
        mixedPort: initialPort,
        httpPort: httpPort,
        socksPort: socksPort,
      );
      SharedPreferencesStorePlatform.instance = backend;
      await storage.init();
      final profile =
          '''
dns: {enable: false}
external-controller: 127.0.0.1:9090
authentication: ["tester:loopback"]
sniffer:
  enable: true
  skip-domain: ['Local Device', '+.protected.example']
proxies:
  - {name: ignored, type: ssr, server: 127.0.0.1, port: 1080}
  - {name: local, tag: legacy, type: socks5, server: 127.0.0.1, port: 1081}
proxy-groups: [{name: GLOBAL, type: select, proxies: [REJECT, DIRECT]}]
rule-providers:
  blocked: {type: inline, behavior: domain, payload: ['+.blocked.example']}
rules:
  - IN-PORT,$initialPort,DIRECT
  - IN-USER,unassigned,REJECT
  - IN-NAME,other,REJECT
  - IN-TYPE,unassigned,REJECT
  - RULE-SET,blocked,REJECT
  - MATCH,REJECT
''';
      await storage.addProfile(
        ProfileConfig(id: 'local', name: 'Local', type: 'file', source: ''),
        content: profile,
      );
      await storage.setActiveProfileId('local');
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        ProfileSelections.key('local', 'GLOBAL'),
        'DIRECT',
      );
      // Neither the GeoIP database nor Wintun is required for a local listener.
      // In particular, keep driver staging away from flutter_tester's directory.
      messenger.setMockMessageHandler('flutter/assets', (_) async => null);
      addTearDown(
        () => messenger.setMockMessageHandler('flutter/assets', null),
      );
      expect(
        await NativeCoreService.instance.initialize(maxAttempts: 1),
        isTrue,
      );
      Future<String> fetch(
        int port, {
        int status = HttpStatus.ok,
        String host = '127.0.0.1',
      }) async {
        final client = _LoopbackHttp().createHttpClient(null)
          ..connectionTimeout = const Duration(seconds: 5)
          ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
        try {
          final request = await client.getUrl(
            Uri.http('$host:${origin.port}', '/'),
          );
          request.headers.set(
            HttpHeaders.proxyAuthorizationHeader,
            'Basic ${base64Encode(utf8.encode('tester:loopback'))}',
          );
          final response = await request.close().timeout(
            const Duration(seconds: 8),
          );
          expect(response.statusCode, status);
          return await response.transform(utf8.decoder).join();
        } finally {
          client.close(force: true);
        }
      }

      final first = AppStateProvider();
      final profiles = ProfilesProvider(
        onPrepared: first.applyProfileRefresh,
        validateConfig: first.testConfiguration,
      );
      addTearDown(profiles.dispose);
      await profiles.loadProfiles();
      try {
        expect(await first.startService(), isTrue, reason: first.serviceError);
        expect((await core.getExternalControllerStatus()).running, isFalse);
        expect(first.probeListener?.port, initialPort);
        expect(await fetch(initialPort), 'local-origin');

        final lifecycle = AppLifecycle.instance;
        Future<void> waitForTraffic(BigInt previous) async {
          final updated = Completer<void>();
          void check() {
            if (!updated.isCompleted &&
                (first.trafficStats?.download ?? BigInt.zero) > previous) {
              updated.complete();
            }
          }

          first.addListener(check);
          try {
            check();
            await updated.future.timeout(const Duration(seconds: 4));
          } finally {
            first.removeListener(check);
          }
        }

        lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
        first.retainLiveStats();
        try {
          await waitForTraffic(BigInt.zero);
          final inactiveTotal = first.trafficStats!.download;
          expect(await fetch(initialPort), 'local-origin');
          await waitForTraffic(inactiveTotal);

          lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
          final hiddenTotal = first.trafficStats!.download;
          expect(await fetch(initialPort), 'local-origin');
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          expect(first.trafficStats!.download, hiddenTotal);
          expect(
            (await core.getTrafficStats()).download,
            greaterThan(hiddenTotal),
          );

          lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
          await waitForTraffic(hiddenTotal);
        } finally {
          first.releaseLiveStats();
          lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
        }

        const blockLoopback = '''
rule-providers:
  local-networks: {type: inline, behavior: ipcidr, payload: ['127.0.0.1/32']}
rules: ['RULE-SET,local-networks,REJECT']''';
        expect(
          await profiles.saveRuleOverrides(
            'local',
            blockLoopback,
            original: '',
          ),
          isTrue,
          reason: profiles.error,
        );
        await fetch(initialPort, status: HttpStatus.badGateway);
        final oldSource = (await storage.getEffectiveProfileConfig('local'))!;
        final oldReport = await RuleProviderService.instance.prepare(
          'local',
          oldSource,
          preferCache: true,
        );
        final blockOther = blockLoopback.replaceFirst(
          '127.0.0.1/32',
          '192.0.2.0/24',
        );
        expect(
          await profiles.saveRuleOverrides(
            'local',
            blockOther,
            original: blockLoopback,
          ),
          isTrue,
          reason: profiles.error,
        );
        expect(await fetch(initialPort), 'local-origin');
        await first.applyProfileRefresh(
          'local',
          oldReport,
          [],
          false,
          oldSource,
        );
        expect(await fetch(initialPort), 'local-origin');
        expect(
          await profiles.saveRuleOverrides('local', '', original: blockOther),
          isTrue,
        );
        expect(await fetch(initialPort), 'local-origin');
        final cycle = profile.replaceFirst(
          'proxies: [REJECT, DIRECT]',
          'proxies: [GLOBAL]',
        );
        final settingsBeforeReload = await storage.getGeneralSettings();
        expect(
          () => ConfigConverter.convertClashYamlToJson(
            cycle,
            generalSettings: settingsBeforeReload,
            requireCompleteRules: true,
          ),
          throwsFormatException,
        );
        // The import guard catches the cycle before FFI. Exercise the core's
        // independent reload guard with the same document in preview mode.
        final invalid = ConfigConverter.convertClashYamlToJson(
          cycle,
          generalSettings: settingsBeforeReload,
        );
        expect(await first.testConfiguration(invalid), isFalse);
        await expectLater(
          first.reloadConfiguration(invalid),
          throwsA(
            predicate((Object error) => error.toString().contains('cycle')),
          ),
        );
        expect(first.isServiceRunning, isTrue);
        expect(await fetch(initialPort), 'local-origin');
        for (final condition in [
          'IN-TYPE,http',
          'IN-NAME,mixed-in',
          'IN-USER,tester',
        ]) {
          await storage.saveProfileConfig(
            'local',
            profile.replaceFirst('IN-PORT,$initialPort', condition),
          );
          expect(await first.refreshRuleSets(), isTrue);
          expect(await fetch(initialPort), 'local-origin', reason: condition);
          final rules = await core.getRulesWindow(
            offset: 0,
            limit: 1,
            refresh: true,
          );
          expect(rules.rules.first.matchedCount, greaterThan(BigInt.zero));
        }
        await storage.saveProfileConfig(
          'local',
          profile.replaceFirst(
            'IN-PORT,$initialPort,DIRECT',
            'IN-PORT,$initialPort,REJECT',
          ),
        );
        expect(await first.refreshRuleSets(), isTrue);
        await fetch(initialPort, status: HttpStatus.badGateway);
        expect(await first.setProxyMode(ProxyMode.global), isTrue);
        final settings = GeneralSettingsProvider();
        addTearDown(settings.dispose);
        await settings.setMixedPort(editedPort);
        await settings.setLogLevel('warn');
        backend.rejectNextWrite = true;
        expect(await first.setProxyMode(ProxyMode.rule), isFalse);
        expect(
          (first.proxyMode, await core.getProxyMode()),
          (ProxyMode.global, 1),
        );
        expect(await fetch(initialPort), 'local-origin');
      } finally {
        await first.stopService();
        first.dispose();
      }
      SharedPreferences.resetStatic();
      await storage.init();
      final restarted = AppStateProvider();
      try {
        expect(
          await restarted.startService(),
          isTrue,
          reason: restarted.serviceError,
        );
        expect(restarted.proxyMode, ProxyMode.global);
        expect((await core.getExternalControllerStatus()).running, isFalse);
        expect(
          await core.getSelectedProxyInGroup(groupName: 'GLOBAL'),
          'DIRECT',
        );
        expect(await fetch(editedPort), 'local-origin');
        final filter = DomainFilterSettings(
          enabled: true,
          patterns: ['localhost', '*.blocked.localhost'],
        );
        await restarted.setDomainFilter(filter);
        for (final mode in ProxyMode.values) {
          expect(await restarted.setProxyMode(mode), isTrue);
          expect(await core.getProxyMode(), 3);
          await fetch(
            editedPort,
            host: 'localhost',
            status: HttpStatus.badGateway,
          );
          await fetch(
            editedPort,
            host: 'sub.blocked.localhost',
            status: HttpStatus.badGateway,
          );
          final rules = await core.getRulesWindow(
            offset: 0,
            limit: 2,
            refresh: true,
          );
          expect(rules.rules, hasLength(2));
          expect(
            rules.rules.every((rule) => rule.matchedCount > BigInt.zero),
            isTrue,
          );
        }
        expect(await fetch(editedPort), 'local-origin');
        await restarted.setDomainFilter(filter.copyWith(enabled: false));
        expect(await core.getProxyMode(), 2);

        await restarted.stopService();
        await storage.setActiveProfileId(null);
        await restarted.setDomainFilter(filter);
        expect(
          await restarted.startService(),
          isTrue,
          reason: restarted.serviceError,
        );
        expect(await fetch(editedPort), 'local-origin');
        await fetch(
          editedPort,
          host: 'localhost',
          status: HttpStatus.badGateway,
        );
        final rules = await core.getRulesWindow(
          offset: 0,
          limit: 1,
          refresh: true,
        );
        expect(rules.rules.single.matchedCount, greaterThan(BigInt.zero));
      } finally {
        await restarted.stopService();
        restarted.dispose();
      }
    },
    skip:
        !Platform.isWindows ||
        !Platform.environment.containsKey(
          'CALIVENE_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR',
        ),
  );
}
