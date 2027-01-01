import 'dart:convert';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/appearance_strings.dart';
import 'package:arcadiaplus/src/providers/navigation_preferences.dart';
import 'package:arcadiaplus/src/screens/navigation_appearance_screen.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/glass_surface.dart';
import 'package:arcadiaplus/src/widgets/navigation_bar.dart';
import 'package:arcadiaplus/src/widgets/page_insets.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _RejectFirstWrite extends InMemorySharedPreferencesStore {
  _RejectFirstWrite() : super.withData({});
  bool reject = true;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (reject) {
      reject = false;
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppMemoryPolicy.constrained.value = false;
  });

  testWidgets('a rejected write restores both the provider and plugin cache', (
    tester,
  ) async {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = _RejectFirstWrite();
    final prefs = NavigationPreferences();
    addTearDown(prefs.dispose);
    await prefs.ready;
    prefs.update(prefs.value.copyWith(blur: 24));
    await tester.pump();
    expect(prefs.saveFailed, isTrue);
    expect(prefs.value.blur, 12);
    expect(
      (await SharedPreferences.getInstance()).containsKey(
        NavigationPreferences.key,
      ),
      isFalse,
    );
    prefs.update(prefs.value.copyWith(blur: 22));
    await tester.pump();
    expect(prefs.saveFailed, isFalse);
    expect(prefs.value.blur, 22);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'drag stretches only the lens and settles on release, reduced=$reduced',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: const Scaffold(
                body: NavigationPreview(
                  appearance: NavigationAppearance(
                    effect: NavigationEffect.liquidGlass,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final indicator = find.byKey(const ValueKey('navigation-indicator'));
        final proxies = find.byKey(const ValueKey('nav-preview-proxies'));
        final settings = find.byKey(const ValueKey('nav-preview-settings'));
        final start = tester.getCenter(proxies);
        final end = tester.getCenter(settings);
        final target = Offset.lerp(start, end, .9)!;
        final originalSize = tester.getSize(settings);
        double widthScale() => tester
            .renderObject<RenderBox>(indicator)
            .getTransformTo(null)
            .entry(0, 0);
        final gesture = await tester.startGesture(start);
        await gesture.moveTo(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getCenter(indicator).dx, closeTo(target.dx, .1));
        expect(widthScale(), reduced ? closeTo(1, .01) : greaterThan(1.06));
        expect(tester.getSize(settings), originalSize);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(widthScale(), closeTo(1, .01));
        expect(tester.getCenter(indicator).dx, closeTo(end.dx, .1));
        expect(tester.binding.transientCallbackCount, 0);
      },
    );
  }

  test('unknown effects and corrupted numeric preferences are bounded', () {
    final value = NavigationAppearance.fromJson({
      'effect': 'future',
      'blur': -4,
      'lift': 2048,
      'tint': double.infinity,
      'elasticity': double.nan,
      'bottomOnWide': 'yes',
    });
    expect(value.effect, NavigationEffect.material);
    expect(value.blur, 0);
    expect(value.lift, NavigationAppearance.maxLift);
    expect(value.tint, const NavigationAppearance().tint);
    expect(value.elasticity, const NavigationAppearance().elasticity);
    expect(value.bottomOnWide, isFalse);
    for (final effect in NavigationEffect.values) {
      final next = value.copyWith(
        effect: effect,
        blur: 999,
        lift: -1,
        tint: 1.2,
        elasticity: -10,
        bottomOnWide: true,
      );
      expect(next.blur, NavigationAppearance.maxBlur);
      expect(next.lift, 0);
      expect(next.tint, 1);
      expect(next.elasticity, 0);
      expect(
        NavigationAppearance.fromJson(next.toJson()).toJson(),
        next.toJson(),
      );
    }
  });

  testWidgets('slider previews coalesce and flush on pause and disposal', (
    tester,
  ) async {
    final prefs = NavigationPreferences();
    await prefs.ready;
    final store = await SharedPreferences.getInstance();
    for (var i = 1; i <= 20; i++) {
      prefs.update(prefs.value.copyWith(blur: i.toDouble()), preview: true);
    }
    expect(store.containsKey(NavigationPreferences.key), isFalse);
    prefs.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await tester.pump();
    expect(jsonDecode(store.getString(NavigationPreferences.key)!)['blur'], 20);
    prefs.update(prefs.value.copyWith(effect: NavigationEffect.aeroGlass));
    prefs.update(prefs.value.copyWith(lift: 56), preview: true);
    prefs.dispose();
    await tester.pump();
    final restored = NavigationPreferences();
    addTearDown(restored.dispose);
    await restored.ready;
    expect(restored.value.effect, NavigationEffect.aeroGlass);
    expect(restored.value.lift, 56);
    expect(restored.value.blur, 20);
  });

  testWidgets(
    'high RSS shares the capsule filter and only OS pressure forces solid',
    (tester) async {
      final prefs = NavigationPreferences();
      addTearDown(prefs.dispose);
      await prefs.ready;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.withTranslucentSurfaces(AppTheme.lightTheme),
          home: ListenableBuilder(
            listenable: prefs,
            builder: (_, _) =>
                Scaffold(body: NavigationPreview(appearance: prefs.value)),
          ),
        ),
      );
      final cache = ImageCache();
      addTearDown(() => AppMemoryPolicy.configure(cache));
      final lens = find.byKey(const ValueKey('navigation-indicator'));
      for (final effect in NavigationEffect.values) {
        prefs.update(prefs.value.copyWith(effect: effect));
        await tester.pumpAndSettle();
        final indicator = tester.element(lens);
        AppMemoryPolicy.sample(cache, 230000000);
        await tester.pump();
        expect(tester.element(lens), same(indicator));
        expect(
          find.byType(BackdropFilter),
          effect.translucent ? findsAtLeast(2) : findsNothing,
        );
        final filters = find.descendant(
          of: lens,
          matching: find.byType(BackdropFilter),
        );
        expect(filters, effect.translucent ? findsWidgets : findsNothing);
        for (final rss in [240000000, 305000000, 230000000]) {
          AppMemoryPolicy.sample(cache, rss);
          await tester.pump();
          expect(AppMemoryPolicy.constrained.value, isTrue);
          expect(filters, findsNothing);
          expect(
            find.byType(BackdropFilter),
            effect.translucent ? findsWidgets : findsNothing,
          );
          expect(tester.element(lens), same(indicator));
        }
        AppMemoryPolicy.sample(cache, null, pressure: true);
        await tester.pump();
        expect(find.byType(BackdropFilter), findsNothing);
        AppMemoryPolicy.sample(cache, 280000000);
        await tester.pump();
        expect(find.byType(BackdropFilter), findsNothing);
        AppMemoryPolicy.sample(cache, 280000000);
        await tester.pump();
        expect(
          find.byType(BackdropFilter),
          effect.translucent ? findsWidgets : findsNothing,
        );
        expect(filters, findsNothing);
        AppMemoryPolicy.sample(cache, 210000000);
        await tester.pump();
        expect(filters, effect.translucent ? findsWidgets : findsNothing);
      }
      prefs.update(
        prefs.value.copyWith(effect: NavigationEffect.gaussian, blur: 0),
      );
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the editor explains solid fallback and restores the saved finish at high RSS',
    (tester) async {
      const style = NavigationAppearance(effect: NavigationEffect.aeroGlass);
      SharedPreferences.setMockInitialValues({
        NavigationPreferences.key: jsonEncode(style.toJson()),
      });
      final prefs = NavigationPreferences();
      addTearDown(prefs.dispose);
      await prefs.ready;
      final cache = ImageCache();
      AppMemoryPolicy.configure(cache);
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppMemoryPolicy.sample(cache, 285000000);
      Future<void> editor(bool contrast) async {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: prefs,
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  highContrast: contrast,
                  size: const Size(390, 800),
                ),
                child: const NavigationAppearanceScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await editor(false);
      final strings = AppearanceStrings.of(
        tester.element(find.byType(NavigationPreview)),
      );
      expect(prefs.value.effect, NavigationEffect.aeroGlass);
      expect(find.byType(BackdropFilter), findsOneWidget);
      AppMemoryPolicy.sample(cache, null, pressure: true);
      await tester.pump();
      expect(find.text(strings.memoryWarning), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      await editor(true);
      expect(find.text(strings.highContrast), findsOneWidget);
      AppMemoryPolicy.sample(cache, 285000000);
      AppMemoryPolicy.sample(cache, 285000000);
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      await editor(false);
      expect(find.text(strings.memoryWarning), findsNothing);
      expect(find.text(strings.highContrast), findsNothing);
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(prefs.value.toJson(), style.toJson());
    },
  );

  testWidgets(
    'glass label contrast at minimum tint over opposing backgrounds',
    (tester) async {
      final key = GlobalKey();
      final ratios = <String, double>{};
      const labels = ['Home', 'Proxies', 'Profiles', 'Requests', 'Settings'];
      final cellWidth = (320 - 12) / labels.length;
      for (final brightness in Brightness.values) {
        final dark = brightness == Brightness.dark;
        for (final seed in [
          null,
          const Color(0xff19a873),
          const Color(0xffff0044),
          const Color(0xffffff00),
        ]) {
          final theme = seed == null
              ? AppTheme.createTheme(AppTheme.defaultTheme, brightness)
              : AppTheme.createDynamicTheme(
                  ColorScheme.fromSeed(
                    seedColor: seed,
                    brightness: brightness,
                    dynamicSchemeVariant: DynamicSchemeVariant.expressive,
                  ),
                  brightness,
                );
          for (final effect in NavigationEffect.values.where(
            (effect) => effect != NavigationEffect.material,
          )) {
            final appearance = NavigationAppearance(effect: effect, tint: 0);
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                home: Scaffold(
                  body: Column(
                    children: [
                      NavigationPreview(appearance: appearance),
                      RepaintBoundary(
                        key: key,
                        child: SizedBox(
                          width: 320,
                          height: 80,
                          child: ColoredBox(
                            color: dark ? Colors.white : Colors.black,
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(40),
                              padding: const EdgeInsets.all(6),
                              appearance: appearance,
                              child: Align(
                                alignment: const Alignment(-.5, 0),
                                child: SizedBox(
                                  width: cellWidth,
                                  height: 68,
                                  child: LiquidIndicator(
                                    appearance: appearance,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final bytes = await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                return await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                );
              } finally {
                image.dispose();
              }
            });
            for (final (index, name) in labels.indexed) {
              final centre = (6 + (index + .5) * cellWidth).round();
              final color = tester.widget<Text>(find.text(name)).style!.color!;
              final ink = color.computeLuminance() + .05;
              for (final y in [22, 35, 52, 58]) {
                for (final dx in [-17, 0, 17]) {
                  final i = (y * 320 + centre + dx) * 4;
                  final surface = Color.fromARGB(
                    255,
                    bytes!.getUint8(i),
                    bytes.getUint8(i + 1),
                    bytes.getUint8(i + 2),
                  );
                  final bg = surface.computeLuminance() + .05;
                  final ratio = dark ? ink / bg : bg / ink;
                  final sample =
                      '${effect.name} ${dark ? "dark" : "light"} $name';
                  if (ratio < (ratios[sample] ?? double.infinity)) {
                    ratios[sample] = ratio;
                  }
                }
              }
            }
          }
        }
      }
      if (const bool.fromEnvironment('CAPTURE_UI')) {
        debugPrint('Contrast samples $ratios');
      }
      expect(
        ratios.values,
        everyElement(greaterThanOrEqualTo(4.5)),
        reason: '$ratios',
      );
    },
  );

  testWidgets(
    'high contrast suppresses all glass filters without losing the effect',
    (tester) async {
      for (final effect in NavigationEffect.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: MediaQuery(
              data: const MediaQueryData(highContrast: true),
              child: Scaffold(
                body: NavigationPreview(
                  appearance: NavigationAppearance(effect: effect),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);
        expect(
          tester
              .widget<NavigationPreview>(find.byType(NavigationPreview))
              .appearance
              .effect,
          effect,
        );
      }
    },
  );

  testWidgets(
    'the compact bar reserves its lift, safe area and keyboard space',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.viewPadding = const FakeViewPadding(bottom: 34);
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      final prefs = NavigationPreferences();
      await prefs.ready;
      addTearDown(prefs.dispose);
      prefs.update(prefs.value.copyWith(effect: NavigationEffect.liquidGlass));
      double? bottom;
      final router = GoRouter(
        routes: [
          ShellRoute(
            builder: (_, _, body) => AdaptiveScaffold(body: body),
            routes: [
              GoRoute(
                path: '/',
                builder: (context, _) {
                  bottom = PageInsets.bottomOf(context);
                  return const Text('home');
                },
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: prefs,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('floating-navigation'));
      for (final lift in [0.0, 24.0, 96.0]) {
        prefs.update(prefs.value.copyWith(lift: lift));
        await tester.pumpAndSettle();
        final bounds = tester.getRect(bar);
        expect(bounds.bottom, closeTo(844 - 34 - lift, .1));
        expect(bottom, greaterThanOrEqualTo(844 - bounds.top));
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(1100, 760);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      prefs.update(prefs.value.copyWith(bottomOnWide: true));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      expect(find.text('home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings, local preview, blur and reset at 320 dp with 2x type',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 790);
      addTearDown(tester.view.reset);
      final prefs = NavigationPreferences();
      addTearDown(prefs.dispose);
      await prefs.ready;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: prefs,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: const NavigationAppearanceScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = AppearanceStrings.of(
        tester.element(find.byType(NavigationPreview)),
      );
      var previous = 0.0;
      for (final name in [
        'home',
        'proxies',
        'profiles',
        'connections',
        'settings',
      ]) {
        final button = find.byKey(ValueKey('nav-preview-$name'));
        final bounds = tester.getRect(button);
        expect(bounds.left, greaterThanOrEqualTo(previous - .01));
        expect(bounds.shortestSide, greaterThanOrEqualTo(48));
        previous = bounds.right;
      }
      await tester.tap(find.byKey(const ValueKey('nav-preview-connections')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('glyph-preview-connections-true')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('nav-preview-home')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('glyph-preview-home-true')),
        findsOneWidget,
      );
      for (final effect in [
        NavigationEffect.aeroGlass,
        NavigationEffect.solid,
        NavigationEffect.gaussian,
      ]) {
        await tester.tap(find.byKey(const ValueKey('navigation-effect')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(MenuItemButton, text.effect(effect)),
        );
        await tester.pumpAndSettle();
        expect(prefs.value.effect, effect);
        expect(
          find.byKey(const ValueKey('navigation-blur')),
          effect == NavigationEffect.solid ? findsNothing : findsOneWidget,
        );
      }
      final blur = find.descendant(
        of: find.byKey(const ValueKey('navigation-blur')),
        matching: find.byType(Slider),
      );
      await tester.ensureVisible(blur);
      await tester.pumpAndSettle();
      final semantics = tester
          .getSemantics(find.bySemanticsLabel('Blur'))
          .getSemanticsData();
      expect(semantics.value, 'σ 12');
      expect(semantics.increasedValue, isNot(semantics.value));
      expect(semantics.decreasedValue, isNot(semantics.value));
      await tester.drag(blur, const Offset(90, 0));
      await tester.pumpAndSettle();
      expect(prefs.value.blur, greaterThan(12));
      await tester.tap(find.byTooltip(text.reset));
      await tester.pumpAndSettle();
      expect(prefs.value.toJson(), const NavigationAppearance().toJson());
      expect(tester.takeException(), isNull);
    },
  );
}
