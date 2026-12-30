import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/dashboard_layout.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/widgets/dashboard_layout_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('each visible panel has exactly one place at either width', () {
    final sections = DashboardSection.values;
    for (var mask = 0; mask < 1 << sections.length; mask++) {
      final layout = DashboardLayout(
        hidden: sections.where((s) => mask & (1 << s.index) != 0),
        density: DashboardDensity.compact,
      );
      for (final wide in [true, false]) {
        final rows = layout.rows(wide: wide);
        final visible = rows.expand((row) => [row.$1, ?row.$2]);
        expect(
          visible,
          unorderedEquals(sections.where((s) => !layout.hidden.contains(s))),
        );
        expect(visible.first, DashboardSection.connection);
        if (!wide) expect(rows.every((row) => row.$2 == null), isTrue);
      }
    }
  });

  test('stored layouts keep density and visibility in the new card order', () {
    final layout = DashboardLayout.decode('''{
      "order": ["exit", "system", "retired", "exit", "connection"],
      "hidden": ["connection", "exit", "retired"],
      "density": "compact"
    }''');
    expect(layout.order, [
      DashboardSection.connection,
      DashboardSection.actions,
      DashboardSection.services,
      DashboardSection.traffic,
      DashboardSection.exit,
      DashboardSection.speed,
    ]);
    expect(layout.hidden, {DashboardSection.exit});
    expect(layout.density, DashboardDensity.compact);
    expect(DashboardLayout.decode(layout.encode()).order, layout.order);
    expect(DashboardLayout.decode('{').order, DashboardSection.values);
  });

  test('a hidden legacy actions card also hid its service checks', () {
    final legacy = DashboardLayout.decode('{"hidden":["actions"]}');
    expect(legacy.hidden, {
      DashboardSection.actions,
      DashboardSection.services,
    });
    final updated = DashboardLayout(
      hidden: {DashboardSection.actions},
      density: DashboardDensity.comfortable,
    );
    expect(DashboardLayout.decode(updated.encode()).hidden, updated.hidden);
  });

  testWidgets(
    'the editor saves visibility and density and discards a cancelled reset',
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
      final actions = find.widgetWithText(SwitchListTile, 'Quick Actions');
      await tester.ensureVisible(actions);
      await tester.tap(actions);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final saved = DashboardLayout.decode(prefs.getString('dashboardLayout'));
      expect(saved.order, DashboardSection.values);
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
