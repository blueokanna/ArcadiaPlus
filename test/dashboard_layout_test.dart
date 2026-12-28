import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/dashboard_layout.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/widgets/dashboard_layout_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('stored layouts recover missing, duplicate and retired sections', () {
    final layout = DashboardLayout.decode('''{
      "order": ["traffic", "retired", "traffic", "connection"],
      "hidden": ["connection", "exit", "retired"],
      "density": "compact"
    }''');
    expect(layout.order, [
      DashboardSection.traffic,
      DashboardSection.connection,
      DashboardSection.actions,
      DashboardSection.exit,
      DashboardSection.system,
    ]);
    expect(layout.hidden, {DashboardSection.exit});
    expect(layout.density, DashboardDensity.compact);
    expect(DashboardLayout.decode(layout.encode()).order, layout.order);
    expect(DashboardLayout.decode('{').order, DashboardSection.values);
  });

  testWidgets(
    'the editor saves order and density and discards a cancelled reset',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService.instance;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDashboardLayoutEditor(context),
                child: const Text('Edit layout'),
              ),
            ),
          ),
        ),
      );
      Future<void> openEditor() async {
        await tester.tap(find.text('Edit layout'));
        await tester.pumpAndSettle();
      }

      await openEditor();
      await tester.tap(find.text('Compact'));
      await tester.pumpAndSettle();
      final handle = find.descendant(
        of: find.widgetWithText(ListTile, 'Traffic Statistics'),
        matching: find.byType(ReorderableDelayedDragStartListener),
      );
      final connection = find.widgetWithText(ListTile, 'Connection');
      final start = tester.getCenter(handle);
      final target = Offset(start.dx, tester.getCenter(connection).dy + 4);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(target);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      final actions = find.widgetWithText(ListTile, 'Quick Actions');
      final toggle = find.descendant(
        of: actions,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final saved = DashboardLayout.decode(prefs.getString('dashboardLayout'));
      expect(saved.order.first, DashboardSection.traffic);
      expect(saved.hidden, {DashboardSection.actions});
      expect(saved.density, DashboardDensity.compact);
      expect(storage.dashboardLayout.value.order, saved.order);

      await openEditor();
      await tester.tap(find.text('Reset'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(storage.dashboardLayout.value.order, saved.order);
      expect(storage.dashboardLayout.value.hidden, saved.hidden);
    },
  );
}
