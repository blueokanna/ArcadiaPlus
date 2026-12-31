import 'support/test_fonts.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/screens/proxies_screen.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/proxy_node_tile.dart';

import 'support/proxy_engine_fake.dart';

class PreviewProvider extends ProxiesProvider {
  PreviewProvider({required FakeEngine engine}) : super(engine: engine);
  @override
  Future<void> loadFromActiveProfile() async {}
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });
  for (final (width, scale, brightness) in [
    (320.0, 2.0, Brightness.dark),
    (1200.0, 1.0, Brightness.light),
  ]) {
    testWidgets('ordered hops and UDP-only controls at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1120);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = FakeEngine();
      final provider = PreviewProvider(engine: engine)
        ..loadFromYaml('''
proxies:
  - {name: Gateway, type: http, server: entry.invalid, port: 443, tls: true}
  - {name: Remote, type: socks4a, server: exit.invalid, port: 1080}
  - {name: Packets, type: masque, server: udp.invalid, port: 443}
proxy-groups:
  - {name: Chain, type: relay, proxies: [Gateway, Remote]}
  - {name: UDP, type: select, proxies: [Packets]}
''');
      await tester.pump();
      engine.isReady = true;
      await tester.pumpWidget(
        ChangeNotifierProvider<ProxiesProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.createTheme(AppTheme.defaultTheme, brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const ProxiesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('TCP relay · 2 hops'), findsOneWidget);
      expect(find.text('HTTPS'), findsOneWidget);
      expect(find.text('SOCKS4a'), findsOneWidget);
      expect(find.byTooltip('Node layout'), findsNothing);
      await tester.tap(find.text('Gateway'));
      expect(engine.calls, isEmpty);
      await tester.tap(find.byIcon(Icons.speed_rounded));
      await tester.pump();
      expect(engine.measures.keys, ['Chain']);
      engine.measures['Chain']!.complete(42);
      await tester.pumpAndSettle();
      expect(find.text('TCP relay · 2 hops'), findsOneWidget);
      expect(find.widgetWithText(LatencyBadge, '42 ms'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Remote');
      await tester.pumpAndSettle();
      expect(find.text('Gateway'), findsNothing);
      expect(find.text('2'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      provider.selectGroup('UDP');
      await tester.pumpAndSettle();
      expect(find.text('MASQUE · UDP'), findsOneWidget);
      expect(find.byIcon(Icons.speed_rounded), findsNothing);
      expect(find.text('Not tested'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
      engine.dispose();
    });
  }
  testWidgets('native keyboard activation and node semantics', (tester) async {
    var taps = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light),
        home: Scaffold(
          body: ProxyNodeTile(
            name: 'Tokyo',
            subtitle: 'SOCKS5',
            selected: true,
            onPressed: () => taps++,
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(
      tester
          .getSemantics(find.byType(FilledButton))
          .getSemanticsData()
          .hasAction(ui.SemanticsAction.tap),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
  for (final width in [320.0, 430.0, 800.0, 1200.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        testWidgets('node page $width text $scale $brightness', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = FakeEngine();
          final provider = PreviewProvider(engine: engine)
            ..loadFromYaml('''
proxies:
  - {name: Tokyo / Primary, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: Singapore / Backup, type: trojan, server: 127.0.0.1, port: 443}
proxy-groups:
  - name: Route
    type: select
    proxies: [Tokyo / Primary, Singapore / Backup, DIRECT, REJECT]
  - name: Automatic
    type: url-test
    proxies: [Tokyo / Primary, Singapore / Backup]
''');
          final boundary = GlobalKey();
          await tester.pumpWidget(
            ChangeNotifierProvider<ProxiesProvider>.value(
              value: provider,
              child: MaterialApp(
                theme: AppTheme.createTheme(AppTheme.defaultTheme, brightness),
                locale: const Locale('en'),
                supportedLocales: const [Locale('en')],
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: RepaintBoundary(
                  key: boundary,
                  child: const ProxiesScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (width >= 1000 && scale == 1) {
            expect(find.byType(ChoiceChip), findsNothing);
          } else {
            expect(find.widgetWithText(ChoiceChip, 'Route'), findsOneWidget);
            final groups = find.byKey(const PageStorageKey('proxy-groups'));
            await tester.drag(groups, Offset(-width, 0));
            await tester.pumpAndSettle();
            expect(
              find.widgetWithText(ChoiceChip, 'Automatic').hitTestable(),
              findsOneWidget,
            );
            await tester.drag(groups, Offset(width, 0));
            await tester.pumpAndSettle();
          }
          final semantics = tester.ensureSemantics();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
          if (const bool.fromEnvironment('CAPTURE_UI') && scale == 1) {
            await tester.runAsync(() async {
              final render =
                  boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await render.toImage();
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final file = File(
                '.dart_tool/ui-previews/nodes-$width-${brightness.name}.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes.buffer.asUint8List());
              image.dispose();
            });
          }
          if (width == 320 && scale == 2) {
            engine.isReady = true;
            final batch = provider.testAllLatencies();
            await tester.pump();
            engine.measures['Tokyo / Primary']!.complete(65);
            engine.measures['Singapore / Backup']!.complete(24);
            await batch;
            await tester.pumpAndSettle();
            expect(engine.calls, isEmpty);
            final best = find.byKey(const ValueKey('lowest-latency'));
            await tester.ensureVisible(best);
            await tester.tap(best);
            await tester.pumpAndSettle();
            expect(engine.calls, ['Singapore / Backup']);
            expect(tester.takeException(), isNull);
          }
          await tester.pumpWidget(const SizedBox());
          provider.dispose();
          engine.dispose();
        });
      }
    }
  }
}
