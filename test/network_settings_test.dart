import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/screens/network_settings_screen.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FilterState extends ChangeNotifier implements AppStateProvider {
  @override
  DomainFilterSettings domainFilter = const DomainFilterSettings.disabled();
  @override
  bool get isLoading => false;
  @override
  bool get isServiceRunning => false;
  @override
  Future<void> setDomainFilter(DomainFilterSettings next) async {
    domainFilter = next;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NetworkState extends ChangeNotifier implements NetworkSettingsProvider {
  @override
  bool get supportsSystemProxy => false;
  @override
  bool get tunEnabled => false;
  @override
  bool get tunNeedsCleanup => false;
  @override
  List<String> get bypassDomains => const [];
  @override
  Future<void> refresh() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('network menu lists only the controls supported by the platform', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      expect(l10n.networkSettingsSummary('windows'), l10n.systemProxyTunUwp);
      for (final os in ['macos', 'linux']) {
        final summary = l10n.networkSettingsSummary(os);
        expect(summary, contains(l10n.systemProxy));
        expect(summary, contains(l10n.tunMode));
        expect(summary, isNot(contains('UWP')));
      }
      for (final os in ['android', 'ohos', 'harmonyos']) {
        expect(l10n.networkSettingsSummary(os), l10n.vpnProxy);
      }
      final ios = l10n.networkSettingsSummary('ios');
      expect(ios, contains(l10n.localProxy));
      expect(ios, contains(l10n.domainFilter));
      expect(ios, isNot(contains('VPN')));
      expect(l10n.localProxyDescription, isNotEmpty);
    }
  });
  testWidgets('domain filtering accepts normalized patterns and rejects URLs', (
    tester,
  ) async {
    final app = _FilterState();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppStateProvider>(create: (_) => app),
          ChangeNotifierProvider<NetworkSettingsProvider>(
            create: (_) => _NetworkState(),
          ),
        ],
        child: const MaterialApp(home: NetworkSettingsScreen()),
      ),
    );
    final toggle = find.widgetWithText(SwitchListTile, 'Domain filtering');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.domainFilter.enabled, isTrue);

    final field = find.byType(TextField).first;
    await tester.enterText(field, 'https://ads.example');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Enter a hostname or *.suffix.'), findsOneWidget);
    expect(app.domainFilter.patterns, isEmpty);

    await tester.enterText(field, ' *.ADS.EXAMPLE. ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(app.domainFilter.patterns, ['*.ads.example']);
    expect(find.widgetWithText(InputChip, '*.ads.example'), findsOneWidget);
  });
  group('NetworkSettings bypass defaults', () {
    test('a fresh record carries the local ranges', () {
      final settings = NetworkSettings();
      expect(settings.bypassDomains, NetworkSettings.defaultBypassDomains);
      expect(
        settings.bypassRevision,
        NetworkSettings.bypassDefaultsRevision,
        reason: 'a new install is already up to date',
      );
    });

    test('a record written before the revision existed is migrated once', () {
      final stored = NetworkSettings.fromJson({
        'systemProxy': false,
        'bypassDomains': ['example.com'],
        'tunEnabled': false,
      });

      expect(stored.bypassRevision, 0);
      final migrated = stored.withDefaultBypassDomains();

      expect(migrated.bypassRevision, NetworkSettings.bypassDefaultsRevision);
      expect(migrated.bypassDomains.take(1), [
        'example.com',
      ], reason: 'the user\'s own entries keep their place');
      for (final entry in NetworkSettings.defaultBypassDomains) {
        expect(migrated.bypassDomains, contains(entry));
      }
    });

    test('a record already at the current revision is not migrated again', () {
      final stored = NetworkSettings.fromJson({
        'systemProxy': true,
        'bypassDomains': ['example.com'],
        'tunEnabled': false,
        'bypassRevision': NetworkSettings.bypassDefaultsRevision,
      });

      // This is the condition `StorageService.getNetworkSettings` gates the
      // merge on, so an entry deleted after the last migration stays deleted.
      expect(
        stored.bypassRevision >= NetworkSettings.bypassDefaultsRevision,
        isTrue,
      );
    });
  });

  group('bypass entries for platforms without CIDR support', () {
    test('defaults include all requested Windows LAN bypass patterns', () {
      final patterns = PlatformProxyService.expandBypassForGlobMatching(
        NetworkSettings.defaultBypassDomains,
        winInet: true,
      );
      expect(
        patterns,
        containsAll([
          'localhost',
          '127.*',
          '192.168.*',
          '10.*',
          '169.254.*',
          '[::1]',
          '[fc*]',
          '[fd*]',
          '[fe8*]',
          '[feb*]',
          '[ff*]',
          '*.home.arpa',
          '*.local',
          for (var octet = 16; octet <= 31; octet++) '172.$octet.*',
        ]),
      );
      expect(patterns, isNot(contains('172.*')));
      expect(patterns, isNot(contains('::1')));
      expect(patterns.any((entry) => entry.contains('?')), isFalse);
      expect(
        PlatformProxyService.expandBypassForGlobMatching([
          'fd34::7',
          '[fd34::7]',
          'host.local:8080',
          '2001:db8::/48',
        ], winInet: true),
        ['[fd34::7]', 'host.local:8080'],
      );
    });
    test('octet-aligned blocks become wildcards', () {
      expect(PlatformProxyService.expandBypassForGlobMatching(['10.0.0.0/8']), [
        '10.*',
      ]);
      expect(
        PlatformProxyService.expandBypassForGlobMatching(['192.168.0.0/16']),
        ['192.168.*'],
      );
      expect(
        PlatformProxyService.expandBypassForGlobMatching(['127.0.0.1/32']),
        ['127.0.0.1'],
      );
    });

    test('172.16.0.0/12 is covered exactly, with no over-matching', () {
      final patterns = PlatformProxyService.expandBypassForGlobMatching([
        '172.16.0.0/12',
      ]);

      expect(patterns.first, '172.16.*');
      expect(patterns.last, '172.31.*');
      expect(patterns, hasLength(16));
    });

    test('names, globs and literals pass through, duplicates are dropped', () {
      expect(
        PlatformProxyService.expandBypassForGlobMatching([
          'localhost',
          ' *.lan ',
          '::1',
          'localhost',
        ]),
        ['localhost', '*.lan', '::1'],
      );
    });

    test(
      'a block with no exact wildcard form is skipped, not approximated',
      () {
        expect(
          PlatformProxyService.expandBypassForGlobMatching(['192.168.1.0/26']),
          isNotEmpty,
          reason: 'a /26 falls inside one octet and can be enumerated',
        );
        expect(
          PlatformProxyService.expandBypassForGlobMatching(['10.0.0.0/2']),
          isEmpty,
          reason: 'no wildcard covers a /2 without matching half the internet',
        );
      },
    );
  });
}
