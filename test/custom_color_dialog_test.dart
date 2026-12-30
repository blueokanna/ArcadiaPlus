import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/custom_color_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/capture_ui.dart';
import 'support/test_fonts.dart';

void main() {
  setUpAll(loadAppFonts);
  Finder field(String name) => find.byKey(ValueKey('color-$name'));
  String value(WidgetTester tester, String name) =>
      tester.widget<TextField>(field(name)).controller!.text;

  Future<void> open(
    WidgetTester tester, {
    required ValueChanged<Color?> onResult,
    double width = 412,
    double scale = 1,
    GlobalKey? capture,
    Color seed = const Color(0xff19a873),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 825);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(key: capture, child: child),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => onResult(
                await showDialog<Color>(
                  context: context,
                  builder: (_) => CustomColorDialog(seed: seed),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'HEX and RGB stay exact and reject incomplete and out-of-range values',
    (tester) async {
      Color? saved;
      await open(tester, onResult: (v) => saved = v);
      final save = find.byType(FilledButton);
      bool canSave() => tester.widget<FilledButton>(save).onPressed != null;
      expect(value(tester, 'hex'), '#19A873');
      for (final invalid in ['#abcd', '12345678', 'ZZ1122']) {
        await tester.enterText(field('hex'), invalid);
        await tester.pump();
        expect(canSave(), isFalse);
      }
      await tester.enterText(field('hex'), 'ff00aB');
      await tester.pump();
      expect(
        [
          for (final c in ['R', 'G', 'B']) value(tester, c),
        ],
        ['255', '0', '171'],
      );
      for (final invalid in ['', '256', '-1', '0.5', '1e2']) {
        await tester.enterText(field('R'), invalid);
        await tester.pump();
        expect(canSave(), isFalse);
        expect(value(tester, 'hex'), 'ff00aB');
      }
      await tester.enterText(field('R'), '0');
      await tester.enterText(field('G'), '255');
      await tester.enterText(field('B'), '003');
      await tester.pumpAndSettle();
      expect(canSave(), isTrue);
      expect(value(tester, 'hex'), '#00FF03');
      expect(value(tester, 'B'), '003');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved, const Color(0xff00ff03));
    },
  );

  testWidgets(
    'the gradient slider selects from black and cancel discards the edit',
    (tester) async {
      Color? saved = Colors.black;
      await open(tester, seed: Colors.black, onResult: (v) => saved = v);
      final hue = find.byType(Slider).first;
      await tester.dragFrom(
        tester.getCenter(hue) - const Offset(100, 0),
        const Offset(100, 0),
      );
      await tester.pumpAndSettle();
      expect(value(tester, 'R'), '0');
      expect(int.parse(value(tester, 'G')), greaterThan(245));
      expect(int.parse(value(tester, 'B')), greaterThan(245));
      await tester.tap(find.byType(Slider).at(1));
      await tester.pumpAndSettle();
      expect(int.parse(value(tester, 'R')), closeTo(128, 1));
      await tester.tap(find.byType(Slider).last);
      await tester.pumpAndSettle();
      expect(int.parse(value(tester, 'R')), closeTo(64, 1));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(saved, isNull);
    },
  );

  for (final (width, scale) in [(320.0, 2.0), (412.0, 1.0)]) {
    testWidgets(
      'colour controls and actions remain reachable at $width and $scale×',
      (tester) async {
        final capture = GlobalKey();
        Color? saved;
        await open(
          tester,
          onResult: (v) => saved = v,
          capture: capture,
          width: width,
          scale: scale,
        );
        await captureTestUi(tester, capture, 'custom-colour-$width');
        expect(find.byType(Slider), findsNWidgets(3));
        tester.view.viewInsets = const FakeViewPadding(bottom: 345);
        await tester.pumpAndSettle();
        await tester.ensureVisible(field('B'));
        await tester.enterText(field('B'), '255');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(saved, const Color(0xff19a8ff));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
