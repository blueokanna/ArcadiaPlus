import 'dart:ui' show SemanticsAction;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/navigation_preferences.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/utils/page_transitions.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/navigation_bar.dart';
import 'package:arcadiaplus/src/widgets/page_insets.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  const items = {
    '/': '首页',
    '/proxies': '代理',
    '/profiles': '配置',
    '/connections': '请求',
    '/settings': '设置',
  };
  const delegates = [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  testWidgets('Chinese preview fits all five labels at 320 dp with 2x text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: delegates,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: NavigationPreview(appearance: NavigationAppearance()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in items.values) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse, reason: label);
    }
  });

  testWidgets('Chinese bar and rail follow the same five routes in order', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        ShellRoute(
          builder: (_, _, child) => AdaptiveScaffold(body: child),
          routes: [
            for (final path in items.keys)
              GoRoute(path: path, builder: (_, _) => Text('page:$path')),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(platform: TargetPlatform.android),
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: delegates,
        routerConfig: router,
      ),
    );
    for (final vertical in [false, true]) {
      if (vertical) tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.byType(TextButton), findsNWidgets(5));
      expect(find.byKey(const ValueKey('nav-/logs')), findsNothing);
      final destinations = tester.semantics
          .simulatedAccessibilityTraversal()
          .where((node) => items.containsValue(node.label));
      expect(
        destinations.map((node) => node.label),
        orderedEquals(items.values),
      );
      var edge = 0.0;
      for (final item in items.entries) {
        final button = find.byKey(ValueKey('nav-${item.key}'));
        final bounds = tester.getRect(button);
        expect(
          vertical ? bounds.top : bounds.left,
          greaterThanOrEqualTo(edge - .01),
        );
        expect(bounds.shortestSide, greaterThanOrEqualTo(48));
        edge = vertical ? bounds.bottom : bounds.right;
        final tooltip = find.ancestor(
          of: button,
          matching: find.byType(Tooltip),
        );
        expect(tester.widget<Tooltip>(tooltip).message, item.value);
        final semantics = tester.getSemantics(button).getSemanticsData();
        expect(semantics.label, item.value);
        expect(semantics.hasAction(SemanticsAction.tap), isTrue);
        await tester.tap(find.text(item.value));
        await tester.pumpAndSettle();
        expect(find.text('page:${item.key}'), findsOneWidget);
        expect(find.byKey(ValueKey('glyph-${item.key}-true')), findsOneWidget);
        for (final path in items.keys) {
          final node = tester.getSemantics(find.byKey(ValueKey('nav-$path')));
          expect(
            node.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(),
            path == item.key,
            reason: 'Selection for $path after opening ${item.key}',
          );
        }
      }
      final next = vertical
          ? LogicalKeyboardKey.arrowDown
          : LogicalKeyboardKey.arrowRight;
      for (final path in items.keys) {
        final active = find.byKey(
          ValueKey('glyph-${router.state.uri.path}-true'),
        );
        Focus.of(tester.element(active)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(next);
        await tester.pumpAndSettle();
        expect(find.text('page:$path'), findsOneWidget);
      }
    }
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('landscape cutouts leave the full rail width in $direction', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(852, 393);
      const cutouts = FakeViewPadding(left: 44, right: 44);
      tester.view.viewPadding = cutouts;
      tester.view.padding = cutouts;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const page = ValueKey('safe-page');
      final router = GoRouter(
        routes: [
          ShellRoute(
            builder: (_, _, child) => Directionality(
              textDirection: direction,
              child: AdaptiveScaffold(body: child),
            ),
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) =>
                    const SafeArea(child: SizedBox.expand(key: page)),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final home = tester.getRect(find.byKey(const ValueKey('nav-/')));
      final content = tester.getRect(find.byKey(page));
      expect(home.width, greaterThanOrEqualTo(48));
      expect(home.center.dx, direction == TextDirection.ltr ? 88 : 764);
      expect(content.left, direction == TextDirection.ltr ? 132 : 44);
      expect(content.width, 852 - 44 * 2 - 88);
    });
  }

  testWidgets(
    'releasing over Settings from a secondary page navigates like a tap',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(
        initialLocation: '/rules',
        routes: [
          ShellRoute(
            builder: (_, _, child) => AdaptiveScaffold(body: child),
            routes: [
              for (final path in ['/settings', '/rules'])
                GoRoute(
                  path: path,
                  builder: (_, _) => Center(child: Text(path)),
                ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final settings = tester.getCenter(
        find.byKey(const ValueKey('nav-/settings')),
      );
      final gesture = await tester.startGesture(settings);
      await gesture.moveBy(const Offset(-32, 0));
      await tester.pump();
      await gesture.moveTo(settings);
      await tester.pump();
      expect(find.text('/rules'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('/settings'), findsOneWidget);
    },
  );

  testWidgets(
    'Windows unmounts the previous destination and restores its scroll offset',
    (tester) async {
      final router = GoRouter(
        routes: [
          for (final path in ['/', '/proxies'])
            GoRoute(
              path: path,
              pageBuilder: (context, state) => buildAppPage(
                state,
                ListView.builder(
                  key: PageStorageKey(path),
                  itemExtent: 50,
                  itemCount: 100,
                  itemBuilder: (_, index) => Text('$path item $index'),
                ),
                transition: AppPageTransition.destination,
              ),
            ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      ScrollPosition position() =>
          tester.state<ScrollableState>(find.byType(Scrollable)).position;
      position().jumpTo(450);
      await tester.pump();

      router.go('/proxies');
      await tester.pump();
      expect(find.byKey(const PageStorageKey('/')), findsNothing);
      expect(position().pixels, 0);

      router.go('/');
      await tester.pump();
      expect(find.byKey(const PageStorageKey('/proxies')), findsNothing);
      expect(position().pixels, 450);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final reduced in [false, true]) {
    testWidgets('navigation retargets and supports keyboard; reduced=$reduced', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(
        routes: [
          ShellRoute(
            builder: (_, _, child) => AdaptiveScaffold(body: child),
            routes: [
              for (final path in [
                '/',
                '/proxies',
                '/profiles',
                '/connections',
                '/settings',
              ])
                GoRoute(
                  path: path,
                  builder: (_, _) => Center(child: Text('page:$path')),
                ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: ThemeData(platform: TargetPlatform.android),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced,
              textScaler: TextScaler.linear(2),
            ),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.byKey(const ValueKey('glyph-/-true'))))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump();
      expect(find.text('page:/proxies'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.byKey(const ValueKey('nav-/settings')));
      await tester.pump();
      await tester.pump();
      expect(find.text('page:/settings'), findsOneWidget);
      if (reduced) {
        expect(
          tester
              .getCenter(find.byKey(const ValueKey('navigation-indicator')))
              .dx,
          closeTo(
            tester.getCenter(find.byKey(const ValueKey('nav-/settings'))).dx,
            0.1,
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(const ValueKey('navigation-indicator'))).dx,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('nav-/settings'))).dx,
          0.1,
        ),
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
      // Pages scroll behind the opaque bar and reserve room for the last item.
      final body = tester.element(
        find
            .ancestor(
              of: find.text('page:/settings'),
              matching: find.byType(Center),
            )
            .first,
      );
      final bar = tester.getRect(find.byType(AppNavigationBar));
      expect(bar.bottom, 844);
      expect(PageInsets.bottomOf(body), closeTo(bar.height, .1));
      final capsule = tester.getRect(
        find.byKey(const ValueKey('floating-navigation')),
      );
      expect(capsule.bottom, bar.bottom - 12);
      expect(capsule.left, greaterThan(bar.left));
      expect(capsule.right, lessThan(bar.right));
      final selected = find.byKey(const ValueKey('glyph-/settings-true'));
      expect(tester.widget<Icon>(selected).icon, Icons.settings_rounded);
      final indicator = find.byKey(const ValueKey('navigation-indicator'));
      expect(tester.getCenter(selected), tester.getCenter(indicator));
      final decoration =
          tester.widget<DecoratedBox>(indicator).decoration as ShapeDecoration;
      expect(
        decoration.color,
        Theme.of(tester.element(indicator)).colorScheme.tertiaryFixed,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final direction in TextDirection.values) {
    testWidgets('relative drag, cancellation and snap in $direction', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(
        routes: [
          ShellRoute(
            builder: (_, _, child) => AdaptiveScaffold(body: child),
            routes: [
              for (final path in ['/', '/proxies', '/profiles'])
                GoRoute(path: path, builder: (_, _) => Text('page:$path')),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: ThemeData(platform: TargetPlatform.android),
          routerConfig: router,
          builder: (context, child) => Directionality(
            textDirection: direction,
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(highContrast: direction == TextDirection.rtl),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sign = direction == TextDirection.rtl ? -1.0 : 1.0;
      expect(find.byType(BackdropFilter), findsNothing);
      final home = tester.getCenter(find.byKey(const ValueKey('nav-/')));
      final proxies = tester.getCenter(
        find.byKey(const ValueKey('nav-/proxies')),
      );
      final halfway = (home.dx + proxies.dx) / 2;
      final lens = find.byKey(const ValueKey('navigation-indicator'));
      final original = tester.element(lens);
      final originalRenderObject = tester.renderObject(lens);
      final reverse = await tester.startGesture(home);
      await reverse.moveTo(home - Offset(sign * 45, 0));
      await tester.pump();
      await reverse.moveTo(home - Offset(sign * 10, 0));
      await tester.pump();
      expect(tester.getCenter(lens).dx, closeTo(home.dx, .1));
      await reverse.moveTo(proxies);
      await tester.pump();
      expect(tester.getCenter(lens).dx, closeTo(proxies.dx, .1));
      expect(find.byKey(const ValueKey('glyph-/proxies-true')), findsOneWidget);
      expect(find.text('page:/'), findsOneWidget);
      await reverse.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(lens).dx, closeTo(home.dx, .1));
      expect(tester.element(lens), same(original));
      expect(tester.renderObject(lens), same(originalRenderObject));
      expect(find.byKey(const ValueKey('glyph-/-true')), findsOneWidget);
      final gesture = await tester.startGesture(home);
      await gesture.moveTo(Offset(halfway, home.dy));
      await tester.pump();

      final indicator = tester.getCenter(
        find.byKey(const ValueKey('navigation-indicator')),
      );
      expect(indicator.dx, closeTo(halfway, 0.1));
      expect(find.text('page:/'), findsOneWidget);
      await gesture.moveTo(proxies - Offset(sign * 10, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('glyph-/proxies-true')), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(const ValueKey('navigation-indicator'))).dx,
        closeTo(proxies.dx, 0.1),
      );
      expect(find.text('page:/proxies'), findsOneWidget);
      expect(find.byKey(const ValueKey('glyph-/proxies-true')), findsOneWidget);
      expect(tester.element(lens), same(original));
      expect(tester.renderObject(lens), same(originalRenderObject));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final size in [
      const Size(390, 844),
      const Size(800, 1280),
      const Size(1280, 800),
      const Size(740, 360),
    ]) {
      testWidgets('$platform navigation routes correctly at $size', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final router = GoRouter(
          routes: [
            ShellRoute(
              builder: (_, _, child) => AdaptiveScaffold(body: child),
              routes: [
                for (final path in [
                  '/',
                  '/proxies',
                  '/profiles',
                  '/connections',
                  '/logs',
                  '/settings',
                ])
                  GoRoute(
                    path: path,
                    builder: (_, _) => Center(child: Text('page:$path')),
                  ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          MaterialApp.router(
            theme: ThemeData(platform: platform),
            routerConfig: router,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Logs'), findsNothing);
        expect(find.text('Requests'), findsOneWidget);
        final settings = find.text('Settings');
        await tester.ensureVisible(settings);
        await tester.tap(settings);
        await tester.pumpAndSettle();
        expect(find.text('page:/settings'), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Rotation preserves the active destination and navigation policy.
        tester.view.physicalSize = Size(size.height, size.width);
        await tester.pumpAndSettle();
        expect(find.text('page:/settings'), findsOneWidget);
        expect(find.text('Logs'), findsNothing);
        expect(find.text('Requests'), findsOneWidget);
        router.push('/logs');
        await tester.pumpAndSettle();
        expect(find.text('page:/logs'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('glyph-/settings-true')),
          findsOneWidget,
        );
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('page:/settings'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
