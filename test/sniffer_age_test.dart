import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:arcadiaplus/src/rust/frb_generated.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/screens/age_key_screen.dart';
import 'package:arcadiaplus/src/screens/sniffer_settings_screen.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/sniffer_settings.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

void main() {
  final library = Platform.environment['ARCADIA_AGE_LIBRARY'];
  test(
    'native bridge accepts the converted profile and returns all three identities',
    () async {
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(File(library!).absolute.path),
      );
      addTearDown(RustLib.dispose);
      final profile = ConfigConverter.convertClashYamlToJson(
        'mixed-port: 7891\ndns: {ipv6: false}\nsniffer: {enable: true, sniff: {QUIC: {ports: [443]}}}\nrules: ["MATCH,DIRECT"]',
        generalSettings: GeneralSettings(
          sniffer: const SnifferSettings(
            ports: {'HTTP': '80,8080-8880'},
            overrideDestination: {'QUIC': true},
            forceDnsMapping: true,
          ),
        ),
      );
      expect(await core.testConfig(configJson: profile), true);
      final routed = ConfigConverter.convertClashYamlToJson('''
mixed-port: 7891
dns:
  nameserver: ['https://192.0.2.53/dns-query', 'quic://192.0.2.54']
  concurrent-encrypted-dns: true
  encrypted-dns-follow-outbound-mode: true
  use-local-host-item-for-proxy: true
  ipv6: false
rules: ['MATCH,DIRECT']
''');
      expect(await core.testConfig(configJson: routed), true);
      final conflicting = jsonDecode(routed);
      conflicting['dns']['fallback'] = ['192.0.2.55'];
      expect(
        await core.testConfig(configJson: jsonEncode(conflicting)),
        isFalse,
      );
      final bad = jsonDecode(profile);
      bad['general']['sniffer']['sniff']['QUIC']['ports'] = [65536];
      await expectLater(
        core.testConfig(configJson: jsonEncode(bad)),
        throwsA(anything),
      );
      for (final algorithm in ['X25519', 'MLKEM768-X25519', 'ED25519']) {
        final bytes = await core.generateAgeKey(algorithm: algorithm);
        try {
          final pair = jsonDecode(utf8.decode(bytes));
          expect(pair['algorithm'], algorithm);
          expect(
            (pair['identity'] as String).startsWith(
              algorithm == 'ED25519'
                  ? '-----BEGIN OPENSSH PRIVATE KEY-----'
                  : 'AGE-SECRET-KEY-',
            ),
            isTrue,
          );
          expect(
            (pair['recipient'] as String).startsWith(
              algorithm == 'ED25519' ? 'ssh-ed25519 ' : 'age1',
            ),
            isTrue,
          );
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      }
    },
    skip: library == null
        ? 'Set ARCADIA_AGE_LIBRARY to the built ArcadiaPlus bridge library'
        : false,
  );
  test('sniffer overrides survive preference round trips and preserve unedited fields', () {
    const yaml = '''
mixed-port: 7891
sniffer:
  enable: false
  skip-domain: ['+.skip.test']
  sniff:
    http: {ports: [80], override-destination: false}
    TLS: {ports: [443, 8443]}
rules: ['MATCH,DIRECT']
''';
    Map convert(GeneralSettings settings) => jsonDecode(
      ConfigConverter.convertClashYamlToJson(yaml, generalSettings: settings),
    )['general']['sniffer'];
    final original = convert(GeneralSettings());
    expect(original['enable'], false);
    const changes = SnifferSettings(
      strategy: 'on',
      forceDnsMapping: false,
      ports: {'HTTP': '80, 8000-8100'},
      overrideDestination: {'QUIC': true},
    );
    final saved = GeneralSettings()
        .copyWith(sniffer: changes)
        .copyWith(ipv6: true);
    final restored = GeneralSettings.fromJson(
      jsonDecode(jsonEncode(saved.toJson())),
    );
    expect(restored.sniffer.toJson(), changes.toJson());
    final merged = convert(restored);
    expect(merged.containsKey('enable'), false);
    expect(merged['strategy'], 'on');
    expect(merged['force-dns-mapping'], false);
    expect(merged['skip-domain'], ['+.skip.test']);
    expect(merged['sniff']['HTTP'], {
      'ports': ['80', '8000-8100'],
      'override-destination': false,
    });
    expect(merged['sniff']['TLS'], original['sniff']['TLS']);
    expect(merged['sniff']['QUIC'], {'override-destination': true});
    expect(
      convert(restored.copyWith(sniffer: const SnifferSettings())),
      original,
    );
    expect(const SnifferSettings().apply(null), isNull);
    expect(
      changes.apply(null)!['sniff'].keys,
      containsAll(SnifferSettings.protocols),
    );
    for (final bad in [
      '0',
      '65536',
      '443.5',
      '80,',
      '443-80',
      '--1',
      List.filled(257, '80').join(','),
    ]) {
      expect(SnifferSettings.parsePorts(bad), isNull);
    }
  });

  testWidgets('sniffer validates port ranges and resets all eight settings', (
    tester,
  ) async {
    SnifferSettings? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SnifferForm(
            initial: const SnifferSettings(
              strategy: 'on',
              forceDnsMapping: true,
              overrideDestination: {'QUIC': true},
            ),
            onSave: (s) async {
              saved = s;
            },
          ),
        ),
      ),
    );
    final field = find.byKey(const ValueKey('sniffer-TLS-ports'));
    Future<void> press(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tester.enterText(field, '65536');
    await press('Save');
    expect(saved, isNull);
    await tester.enterText(field, '443, 8443');
    await press('Save');
    expect(saved?.ports['TLS'], '443, 8443');
    await press('Reset all to profile defaults');
    await press('Save');
    expect(saved?.isEmpty, true);
  });

  testWidgets(
    'age masks identity, wipes native bytes and discards late results on background',
    (tester) async {
      final Uint8List bytes = utf8.encode(
        jsonEncode({
          'algorithm': 'X25519',
          'recipient': 'public-recipient',
          'identity': 'test-identity',
        }),
      );
      final pending = Completer<Uint8List>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AgeKeyScreen(
            generate: (s) async {
              expect(s, 'X25519');
              if (calls++ == 0) return bytes;
              return pending.future;
            },
          ),
        ),
      );
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      expect(bytes, everyElement(0));
      expect(find.text('public-recipient'), findsOneWidget);
      expect(find.text('test-identity'), findsNothing);
      await tester.tap(find.text('Reveal identity'));
      await tester.pumpAndSettle();
      expect(find.text('test-identity'), findsOneWidget);
      Future<void> background() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }

      await background();
      expect(find.text('test-identity'), findsNothing);
      await tester.tap(find.text('Generate'));
      await background();
      final lateResult = utf8.encode('unavailable');
      pending.complete(lateResult);
      await tester.pumpAndSettle();
      expect(lateResult, everyElement(0));
      expect(find.text('Generate'), findsOneWidget);
    },
  );
}
