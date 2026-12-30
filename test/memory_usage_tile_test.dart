import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/memory_usage_tile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'the memory tile shows unavailable, live and over-budget data at 2×',
    (tester) async {
      final samples = ValueNotifier<ProcessMemory>((
        residentBytes: null,
        peakBytes: null,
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
      expect(find.text('—'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      samples.value = (residentBytes: 229600000, peakBytes: 384000001);
      await tester.pump();
      expect(find.text('229.6 MB'), findsOneWidget);
      expect(find.text('Peak 384 MB / 300 MB'), findsOneWidget);
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(indicator.value, closeTo(.765, .001));
      expect(tester.takeException(), isNull);
    },
  );
}
