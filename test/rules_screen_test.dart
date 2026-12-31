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

  testWidgets('unchanged rule polls preserve rows and hits refresh in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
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
