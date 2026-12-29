import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/update_provider.dart';
import 'package:arcadiaplus/src/screens/about_screen.dart';
import 'package:arcadiaplus/src/screens/basic_config_screen.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/update_service.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_fonts.dart';

class _Core extends ChangeNotifier implements AppStateProvider {
  @override
  String get version => 'Corduit v0.5.1';
  @override
  String get buildInfo => 'x86_64';
  @override
  ProxyMode get proxyMode => ProxyMode.rule;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OfflineUpdates extends Fake implements UpdateService {
  @override
  Future<AvailableUpdate?> checkForUpdate() async => null;
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    PackageInfo.setMockInitialValues(
      appName: 'ArcadiaPlus',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  const locale = Locale('zh', 'CN');
  final labels = AppLocalizations(locale);
  final pageScroll = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  Future<void> show(WidgetTester tester, Widget page) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppStateProvider>(create: (_) => _Core()),
          ChangeNotifierProvider(create: (_) => GeneralSettingsProvider()),
          ChangeNotifierProvider(
            create: (_) => UpdateProvider(service: _OfflineUpdates()),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'about lists the current core and retains the bundled license link',
    (tester) async {
      await show(tester, const AboutScreen());
      await tester.scrollUntilVisible(
        find.text('Shadowsocks 2022'),
        350,
        scrollable: pageScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('Shadowsocks 2022'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(labels.aboutViewLicense),
        350,
        scrollable: pageScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text(labels.licenseName, findRichText: true), findsOneWidget);
      expect(find.textContaining('???', findRichText: true), findsNothing);
      expect(find.text(labels.aboutViewLicense), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'controller dialog rejects whitespace and clearing a secret disables the API',
    (tester) async {
      await show(tester, const BasicConfigScreen());
      final provider = tester
          .element(find.byType(BasicConfigScreen))
          .read<GeneralSettingsProvider>();
      await provider.setExternalController('127.0.0.1:9090');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(labels.secret),
        300,
        scrollable: pageScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text(labels.controllerNeedsSecret), findsOneWidget);

      Future<void> edit(String value) async {
        await tester.enterText(find.byType(TextFormField), value);
        await tester.tap(find.text(labels.save));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text(labels.secret));
      await tester.pumpAndSettle();
      await edit('invalid value');
      expect(find.byType(TextFormField), findsOneWidget);
      expect(provider.secret, isNull);
      await edit('local.test-token');
      expect(provider.secret, 'local.test-token');
      expect(find.text('local.test-token'), findsNothing);
      expect(find.text(labels.controllerNeedsSecret), findsNothing);
      await tester.tap(find.text(labels.secret));
      await tester.pumpAndSettle();
      await edit('');
      expect(provider.secret, isNull);
      expect(find.text(labels.controllerNeedsSecret), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
