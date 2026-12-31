import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/service_checks_card.dart';
import 'package:arcadiaplus/src/widgets/network_speed_card.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';

import 'support/test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('service catalogue at 320 dp with 2x type in $locale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final diagnostics = DashboardDiagnostics()
        ..configure((
          proxy: false,
          listener: null,
          mode: ProxyMode.rule,
        ), visible: true);
      addTearDown(diagnostics.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              highContrast: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  ServiceChecksCard(diagnostics: diagnostics),
                  NetworkSpeedCard(diagnostics: diagnostics),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final labels = AppLocalizations(locale);
      await tester.tap(find.text(labels.serviceGroupEssentials));
      await tester.pumpAndSettle();
      final menu = find.text(labels.serviceGroupWeb);
      expect(menu, findsOneWidget);
      expect(tester.getRect(menu).right, lessThanOrEqualTo(320));
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(DashboardService.duckDuckGo)),
        findsOneWidget,
      );
      final server = find.byTooltip(labels.speedServer);
      await tester.ensureVisible(server);
      await tester.pumpAndSettle();
      await tester.tap(server);
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('speed-server-choices'));
      expect(sheet, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Intercon · Voronezh'),
        100,
        scrollable: find
            .descendant(of: sheet, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Intercon · Voronezh'));
      await tester.pumpAndSettle();
      expect(diagnostics.speedServerChoice, 'intercon');
      expect(tester.takeException(), isNull);
    });
  }
}
