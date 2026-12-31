import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/memory_usage_tile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all memory labels preserve localized names and mark the estimate', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final labels = AppLocalizations(locale);
      expect(labels.coreMemory, isNot(contains('?')), reason: '$locale');
      expect(labels.appMemory, isNot(contains('?')), reason: '$locale');
      expect(labels.appMemory, endsWith('≈'), reason: '$locale');
    }
  });
  testWidgets(
    'memory is split into equal columns and refuses negative estimates at 2×',
    (tester) async {
      final samples = ValueNotifier<ProcessMemory>((
        residentBytes: null,
        coreBytes: null,
      ));
      addTearDown(samples.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: MemoryUsageTile(samples: samples),
              ),
            ),
          ),
        ),
      );
      expect(find.text('—'), findsNWidgets(2));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final initial = tester.getSize(
        find.byKey(const ValueKey('process-memory')),
      );
      samples.value = (residentBytes: 229600000, coreBytes: 15000000);
      await tester.pump();
      expect(find.text('15 MB'), findsOneWidget);
      expect(find.text('214.6 MB'), findsOneWidget);
      final bars = find.byType(LinearProgressIndicator);
      expect(bars, findsNWidgets(2));
      expect(tester.getSize(bars.first), tester.getSize(bars.last));
      expect(
        tester.getSize(find.byKey(const ValueKey('process-memory'))),
        initial,
      );
      expect(tester.widget<LinearProgressIndicator>(bars.first).value, .05);
      expect(
        tester.widget<LinearProgressIndicator>(bars.last).value,
        closeTo(.715, .001),
      );
      samples.value = (residentBytes: 100, coreBytes: 200);
      await tester.pump();
      expect(find.text('—'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
