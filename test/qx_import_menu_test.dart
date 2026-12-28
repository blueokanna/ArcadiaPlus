import 'dart:convert';

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/rule_resource.dart';
import 'package:arcadiaplus/src/widgets/rule_import_menu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const text = '[filter_remote]\nhttps://rules.test/one';
  RuleEntry row(String name, QxOptions qx) =>
      (name: name, detail: '', qx: qx, uri: Uri.https('rules.test', '/$name'));

  for (final scenario in [
    'wrong device',
    'cancel',
    'download error',
    'confirm',
  ]) {
    testWidgets(
      'QX import checks device before download and updates the draft only on confirmation ($scenario)',
      (tester) async {
        final device = scenario == 'wrong device' ? 'other' : 'phone';
        final draft = TextEditingController(text: text);
        addTearDown(draft.dispose);
        final downloads = <Uri>[];
        final busy = <bool>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RuleImportMenu(
                controller: draft,
                enabled: true,
                onBusy: busy.add,
                previewCatalog: (input) async {
                  expect(input, text);
                  return [
                    row(
                      'disabled',
                      const QxOptions(false, false, 86400, null, []),
                    ),
                    row(
                      'rewrite',
                      const QxOptions(true, true, 86400, null, []),
                    ),
                    row(
                      'one',
                      const QxOptions(true, false, 900, 'home', ['phone']),
                    ),
                  ];
                },
                fetch: (uri) async {
                  downloads.add(uri);
                  if (scenario == 'download error') {
                    throw const FormatException('token=private');
                  }
                  return 'host,test.example,REJECT';
                },
              ),
            ),
          ),
        );
        Future<void> tap(String label) async {
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        }

        await tester.tap(find.byTooltip('Import rules and presets'));
        await tester.pumpAndSettle();
        await tap('Parse current text');
        await tester.pump(const Duration(milliseconds: 500));
        for (final title in ['disabled', 'rewrite']) {
          final tile = find.ancestor(
            of: find.text(title),
            matching: find.byType(ListTile),
          );
          expect(tester.widget<ListTile>(tile).onTap, isNull);
        }
        await tap('one');
        await tester.enterText(find.byType(TextFormField), device);
        await tap('Continue');
        expect(downloads, isEmpty);
        if (device == 'other') {
          expect(
            find.textContaining('restricted to other devices'),
            findsOneWidget,
          );
          await tap('OK');
        } else if (scenario == 'download error') {
          await tap('Continue');
          expect(downloads, [Uri.parse('https://rules.test/one')]);
          expect(find.textContaining('Your draft was kept'), findsOneWidget);
          expect(find.textContaining('token=private'), findsNothing);
          await tap('OK');
        } else {
          expect(find.textContaining('One-time copy'), findsOneWidget);
          await tap('Continue');
          for (
            var i = 0;
            i < 50 && find.text('Import 1 rules').evaluate().isEmpty;
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.pump(const Duration(milliseconds: 500));
          expect(downloads, [Uri.parse('https://rules.test/one')]);
          expect(
            find.textContaining('including direct and reject'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Automatic updates are off'),
            findsOneWidget,
          );
          await tap(scenario == 'confirm' ? 'Continue' : 'Cancel');
          for (var i = 0; i < 100 && busy.last; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        await tester.pumpAndSettle();
        expect(busy, [true, false]);
        if (scenario == 'confirm') {
          expect(jsonDecode(draft.text), {
            'rules': ['DOMAIN,test.example,home'],
          });
        } else {
          expect(draft.text, text);
        }
      },
    );
  }
}
