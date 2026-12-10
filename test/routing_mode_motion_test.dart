import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/widgets/routing_mode_selector.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'routing shapes keep press, selection and reversal coherent, reduced=$reduced',
      (tester) async {
        var mode = ProxyMode.rule;
        late StateSetter select;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: StatefulBuilder(
                  builder: (context, update) {
                    select = update;
                    return Center(
                      child: SizedBox(
                        width: 410,
                        child: RoutingModeSelector(
                          mobile: true,
                          mode: mode,
                          onChanged: (value) => update(() => mode = value),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        final global = find.text('Global Proxy');
        final button = find.ancestor(
          of: global,
          matching: find.byType(TextButton),
        );
        final original = tester.element(button);
        (double, Color) surface() {
          final finder = find
              .ancestor(
                of: button,
                matching: find.byWidgetPredicate(
                  (widget) => widget is CustomPaint && widget.painter != null,
                ),
              )
              .first;
          final widget = tester.widget<CustomPaint>(finder);
          final canvas = TestRecordingCanvas();
          widget.painter!.paint(canvas, tester.getSize(finder));
          final args = canvas.invocations.first.invocation.positionalArguments;
          return ((args[0] as RRect).tlRadiusX, (args[1] as Paint).color);
        }

        final idle = surface();
        final hold = await tester.startGesture(tester.getCenter(global));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(surface().$1, reduced ? idle.$1 : lessThan(idle.$1));
        await hold.up();
        await tester.pump();
        expect(mode, ProxyMode.global);
        expect(tester.element(button), same(original));
        await tester.pump(const Duration(milliseconds: 50));
        final duringSelection = surface();
        expect(duringSelection.$2, isNot(idle.$2));
        select(() => mode = ProxyMode.rule);
        await tester.pump();
        expect(surface(), reduced ? idle : duringSelection);
        await tester.pumpAndSettle();
        expect(surface(), idle);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
