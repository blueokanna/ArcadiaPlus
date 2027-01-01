import 'dart:convert';

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/screens/rules_screen.dart';
import 'package:arcadiaplus/src/services/ohos_vpn_client.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _channel = MethodChannel('rules-screen-test');

class _State extends ChangeNotifier implements AppStateProvider {
  int ruleViews = 0;

  @override
  void retainRuleView() => ruleViews++;

  @override
  void releaseRuleView() => ruleViews--;

  @override
  Future<OhosVpnClient?> prepareRuleSource() async =>
      const OhosVpnClient(_channel, 'session');

  @override
  List<String> configWarnings = const [];

  @override
  RuleProviderReport ruleSetReport = const RuleProviderReport.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _State state;
  int reads = 0;
  int hits = 0;

  setUp(() {
    state = _State();
    reads = hits = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'rules');
      reads++;
      return jsonEncode({
        'total': 1,
        'offset': 0,
        'total_matches': '$hits',
        'rows': [
          {
            'rule_type': 'DOMAIN',
            'payload': 'example.invalid',
            'outbound': 'DIRECT',
            'matched_count': '$hits',
          },
        ],
      });
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    addTearDown(state.dispose);
  });

  Widget page() => ChangeNotifierProvider<AppStateProvider>.value(
    value: state,
    child: const MaterialApp(home: RulesScreen()),
  );

  testWidgets('scroll and search request only 20 rules at a time', (
    tester,
  ) async {
    final calls = <(String?, int)>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      final request = jsonDecode((call.arguments as Map)['argument']);
      final offset = request['offset'] as int;
      final needle = request['needle'] as String?;
      expect(request['limit'], 20);
      calls.add((needle, offset));
      return jsonEncode({
        'total': 6000,
        'offset': offset,
        'total_matches': '0',
        'rows': [
          for (var i = offset; i < offset + 20; i++)
            {
              'rule_type': 'DOMAIN',
              'payload': '${needle ?? 'row'}-$i.example',
              'outbound': 'DIRECT',
              'matched_count': '0',
            },
        ],
      });
    });
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    for (final needle in [null, 'search']) {
      if (needle != null) {
        await tester.enterText(find.byType(EditableText).first, needle);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
      }
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(2300);
      await tester.pumpAndSettle();
      expect(calls.where((r) => r.$1 == needle && r.$2 > 0), isNotEmpty);
      scroll.position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('${needle ?? 'row'}-0.example'), findsOneWidget);
    }
    expect(calls.length, lessThan(12));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unchanged rule polls preserve rows and hits refresh in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(state.ruleViews, 1);
    final payload = find.text('example.invalid');
    final first = tester.widget(payload);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(reads, 2);
    expect(tester.widget(payload), same(first));
    hits = 137;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('137'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(state.ruleViews, 0);
    await tester.pump(const Duration(seconds: 10));
    expect(reads, 3);
  });

  testWidgets('long warning and provider lists build on demand', (
    tester,
  ) async {
    state.configWarnings = List.generate(1000, (i) => 'warning-$i');
    state.ruleSetReport = RuleProviderReport(
      paths: const {},
      states: List.generate(
        1000,
        (i) => RuleProviderState(
          name: 'provider-$i',
          behavior: 'domain',
          entries: 1,
          skipped: 0,
          updatedAt: null,
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.textContaining('warning-0'), findsOneWidget);
    expect(find.textContaining('warning-999'), findsNothing);
    expect(find.text('provider-999'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('provider-20'),
      1000,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 90,
    );
    await tester.pumpAndSettle();
    expect(find.text('provider-20'), findsOneWidget);
    expect(find.text('provider-999'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
