import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/utils/navigation.dart';
import 'package:arcadiaplus/src/utils/page_transitions.dart';
import 'package:arcadiaplus/src/widgets/fluid_page.dart';
import 'package:arcadiaplus/src/widgets/settings_picker.dart';

/// A miniature of the app's router: one shell, destination routes that replace
/// each other, and a sub-page that is pushed from them.
GoRouter _testRouter() {
  return GoRouter(
    initialLocation: '/',
    routes: [
      ShellRoute(
        builder: (context, state, child) => Scaffold(body: child),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) => buildAppPage(
              state,
              const Text('HOME'),
              transition: AppPageTransition.destination,
            ),
          ),
          GoRoute(
            path: '/proxies',
            pageBuilder: (context, state) => buildAppPage(
              state,
              const Text('PROXIES'),
              transition: AppPageTransition.destination,
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => buildAppPage(
              state,
              const _PickerPage('SETTINGS'),
              transition: AppPageTransition.destination,
            ),
          ),
          GoRoute(
            path: '/rules',
            pageBuilder: (context, state) => buildAppPage(
              state,
              const _PickerPage('RULES'),
              transition: AppPageTransition.hierarchical,
            ),
          ),
        ],
      ),
    ],
  );
}

class _PickerPage extends StatelessWidget {
  const _PickerPage(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(name)),
    body: MotionSection(
      index: 1,
      child: SettingsPicker(
        label: 'Directory',
        value: 'a',
        options: const {'a': 'Active directory', 'b': 'Other directory'},
        leading: Icons.folder_outlined,
        onChanged: (_) {},
      ),
    ),
  );
}

void main() {
  testWidgets(
    'the first frame of a pushed wallpaper page has its final vertical layout',
    (tester) async {
      final router = _testRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.withTranslucentSurfaces(AppTheme.lightTheme),
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      router.push('/rules');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final trigger = find.text('Directory');
      final firstY = tester.getTopLeft(trigger).dy;
      await tester.pump(const Duration(milliseconds: 32));
      expect(tester.getTopLeft(trigger).dy, closeTo(firstY, .01));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(trigger).dy, closeTo(firstY, .01));
    },
  );

  testWidgets('system back and destination replacement remove page menus', (
    tester,
  ) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.push('/rules');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Directory'));
    await tester.pumpAndSettle();
    expect(find.text('Other directory'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump();
    expect(find.text('Other directory'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);

    router.go('/settings');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Directory'));
    await tester.pumpAndSettle();
    expect(find.text('Other directory'), findsOneWidget);
    router.go('/proxies');
    await tester.pump();
    expect(find.text('Other directory'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('PROXIES'), findsOneWidget);
  });

  testWidgets('a tab reverses in place when selected again during its exit', (
    tester,
  ) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final home = tester.element(find.text('HOME'));
    final route = ModalRoute.of(home);
    router.go('/proxies');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(ModalRoute.of(tester.element(find.text('PROXIES'))), same(route));
    final progress = FluidPage.animationOf(home)!.value;
    expect(progress, inExclusiveRange(0, 1));
    router.go('/');
    await tester.pump();
    expect(tester.element(find.text('HOME')), same(home));
    expect(FluidPage.animationOf(home)!.value, closeTo(progress, .0001));
    await tester.pumpAndSettle();
    expect(find.text('PROXIES', skipOffstage: false), findsNothing);
    expect(FluidPage.animationOf(home)!.value, 1);
    expect(router.canPop(), isFalse);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'constrained navigation retains spatial motion on one opaque page',
    (tester) async {
      final router = _testRouter();
      addTearDown(router.dispose);
      AppMemoryPolicy.constrained.value = true;
      addTearDown(() => AppMemoryPolicy.constrained.value = false);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      for (final label in ['HOME', 'PROXIES']) {
        if (label == 'PROXIES') {
          router.go('/proxies');
          await tester.pump();
          expect(find.text('HOME', skipOffstage: false), findsNothing);
        }
        await tester.pump(const Duration(milliseconds: 40));
        final page = tester.element(find.text(label));
        expect(FluidPage.animationOf(page)!.value, inExclusiveRange(0, 1));
        final layers = tester.widgetList<FadeTransition>(
          find.descendant(
            of: find.byType(FluidPage),
            matching: find.byType(FadeTransition),
          ),
        );
        expect(layers, isNotEmpty);
        for (final layer in layers) {
          expect(layer.opacity.value, 1);
        }
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'an explicitly pushed destination has an independent return gesture',
    (tester) async {
      final router = _testRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final homeRoute = ModalRoute.of(tester.element(find.text('HOME')));
      router.push('/proxies');
      await tester.pumpAndSettle();
      expect(router.canPop(), isTrue);
      expect(
        ModalRoute.of(tester.element(find.text('PROXIES'))),
        isNot(same(homeRoute)),
      );
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(ModalRoute.of(tester.element(find.text('HOME'))), same(homeRoute));
    },
  );

  testWidgets(
    'enabling reduced motion removes outgoing tabs in the same frame',
    (tester) async {
      final router = _testRouter();
      final reduce = ValueNotifier(false);
      addTearDown(router.dispose);
      addTearDown(reduce.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reduce,
            child: child,
            builder: (context, value, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: value),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/proxies');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text('HOME'), findsOneWidget);
      reduce.value = true;
      await tester.pump();
      expect(find.text('HOME', skipOffstage: false), findsNothing);
      expect(
        FluidPage.animationOf(tester.element(find.text('PROXIES')))!.value,
        1,
      );
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('a pushed page uses a platform-interactive Material route', (
    tester,
  ) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    router.push('/rules');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Both pages participate in the platform transition until it settles.
    expect(find.text('RULES'), findsOneWidget);
    expect(find.text('HOME'), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.text('RULES'))),
      isA<PageRoute<void>>(),
    );

    await tester.pumpAndSettle();
    expect(find.text('RULES'), findsOneWidget);
    expect(router.canPop(), isTrue);
  });

  testWidgets('the system back gesture returns to the page that was below', (
    tester,
  ) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    router.push('/rules');
    await tester.pumpAndSettle();
    expect(find.text('RULES'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue);
    expect(find.text('RULES'), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('the back affordance pops a pushed page', (tester) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    router.push('/rules');
    await tester.pumpAndSettle();

    popOrGoSettings(tester.element(find.text('RULES')));
    await tester.pumpAndSettle();

    expect(find.text('RULES'), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('the back affordance jumps to Settings when nothing was pushed', (
    tester,
  ) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    popOrGoSettings(tester.element(find.text('HOME')));
    await tester.pumpAndSettle();

    expect(find.text('SETTINGS'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
  });

  testWidgets('a destination replacement leaves no back stack', (tester) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    router.go('/proxies');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Never below 1.0: a scaled-down page would expose the backdrop around
    // its edges, which is the one thing this motion exists to avoid.
    expect(
      ModalRoute.of(tester.element(find.text('PROXIES'))),
      isA<PageRoute<void>>(),
    );

    await tester.pumpAndSettle();
    expect(find.text('PROXIES'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(router.canPop(), isFalse);
  });
}
