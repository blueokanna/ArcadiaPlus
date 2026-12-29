import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/widgets/fluid_page.dart';
import 'package:arcadiaplus/src/widgets/app_bottom_sheet.dart';
import 'package:arcadiaplus/src/widgets/motion_translation.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';

void main() {
  testWidgets(
    'paint-only motion preserves pixel travel and hit tests through resize',
    (tester) async {
      final offset = ValueNotifier(Offset.zero);
      addTearDown(offset.dispose);
      final position = Animation<Offset>.fromValueListenable(offset);
      var taps = 0;
      var builds = 0;
      Widget scene(double width) => Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: 50,
            child: MotionTranslation(
              position: position,
              child: Builder(
                builder: (_) {
                  builds++;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                    child: const SizedBox.expand(key: ValueKey('moving-box')),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(scene(50));
      offset.value = const Offset(25, 20);
      await tester.pump();
      expect(builds, 1);
      final box = find.byKey(const ValueKey('moving-box'));
      expect(tester.getTopLeft(box), offset.value);
      await tester.tapAt(const Offset(12, 15));
      await tester.tapAt(const Offset(40, 35));
      expect(taps, 1);
      await tester.pumpWidget(scene(100));
      expect(tester.getTopLeft(box), offset.value);
      await tester.pumpWidget(const SizedBox.shrink());
      offset.value = Offset.zero;
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'sheet content follows the same route through entrance and dismissal',
    (tester) async {
      Animation<double>? progress;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppBottomSheet<void>(
                context: context,
                builder: (context) {
                  progress = FluidPage.animationOf(context);
                  return const MotionSection(
                    index: 1,
                    child: SizedBox(height: 180, child: Text('Sheet')),
                  );
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress!.value, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(progress!.value, 1);
      Navigator.of(tester.element(find.text('Sheet'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(progress!.value, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(find.text('Sheet'), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('nested sections share one finite page timeline', (tester) async {
    Animation<double>? parent;
    Animation<double>? nested;
    await tester.pumpWidget(
      MaterialApp(
        home: FluidPage(
          child: Builder(
            builder: (context) {
              parent = FluidPage.animationOf(context);
              return FluidPage(
                child: Builder(
                  builder: (context) {
                    nested = FluidPage.animationOf(context);
                    return const Text('nested');
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    expect(identical(parent, nested), isTrue);
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });
  testWidgets(
    'short empty-state labels stay centered across the full viewport',
    (tester) async {
      tester.view.physicalSize = const Size(380, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: FluidEmptyState(
                    icon: Icons.power_off,
                    title: 'Stopped',
                    message: 'Start service',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(tester.getCenter(find.text('Stopped')).dx, closeTo(190, .1));
      expect(
        tester.getCenter(find.byIcon(Icons.power_off)).dx,
        closeTo(190, .1),
      );
    },
  );

  testWidgets('visible rows share the page clock without delayed tickers', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FluidPage(
          child: Column(
            children: [
              for (var i = 0; i < 8; i++)
                StaggeredListItem(index: i, child: Text('row $i')),
            ],
          ),
        ),
      ),
    );
    final rows = tester
        .widgetList<FadeTransition>(
          find.descendant(
            of: find.byType(StaggeredListItem),
            matching: find.byType(FadeTransition),
          ),
        )
        .toList();
    expect(rows.length, 8);
    await tester.pump(const Duration(milliseconds: 160));
    expect(rows.first.opacity.value, greaterThan(rows.last.opacity.value));
    // Eight phased reveals still use the page's single active ticker.
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });
  for (final reduced in [false, true]) {
    testWidgets('finite fluid entry respects reduced motion=$reduced', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: const Scaffold(
              body: FluidPage(
                child: FluidEmptyState(
                  icon: Icons.power_off_rounded,
                  title: 'Stopped',
                  message: 'Start the service',
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.binding.transientCallbackCount,
        reduced ? 0 : greaterThan(0),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('backgrounding ends motion without resuming an idle ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: FluidPage(child: Text('page'))),
    );
    final lifecycle = AppLifecycle.instance;
    addTearDown(
      () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
    );
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.binding.transientCallbackCount, 1);
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.transientCallbackCount, 0);
  });
}
