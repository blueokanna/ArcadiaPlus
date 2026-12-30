import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/protocol_directory.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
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

import 'support/capture_ui.dart';
import 'support/test_fonts.dart';

void main() {
  group('adaptive settings and protocol directory', () {
    setUpAll(loadAppFonts);
    for (final (width, scale, locale, mode) in [
      (320.0, 2.0, const Locale('en'), Brightness.dark),
      (360.0, 1.5, const Locale('zh', 'CN'), Brightness.light),
      (412.0, 1.0, const Locale('zh', 'CN'), Brightness.dark),
      (960.0, 1.0, const Locale('en'), Brightness.light),
    ]) {
      testWidgets('ports, validation and overrides at $width / $scale', (
        tester,
      ) async {
        final capture = GlobalKey();
        final zh = locale.languageCode == 'zh';
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.createTheme(AppTheme.defaultTheme, mode),
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: capture, child: child!),
            ),
            home: Scaffold(
              body: SnifferForm(
                initial: const SnifferSettings(
                  ports: {'HTTP': '80, 8080-8880'},
                ),
                onSave: (value) async =>
                    fail('Invalid range must prevent saving'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await captureTestUi(tester, capture, 'sniffer-$width-$scale');
        for (final p in SnifferSettings.protocols) {
          await tester.enterText(
            find.byKey(ValueKey('sniffer-$p-ports')),
            '65536',
          );
        }
        final save = find.text(zh ? '保存' : 'Save');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final errors = find.text(
          zh ? '请输入 1–65535 内的端口或范围' : 'Enter ports or ranges within 1–65535',
        );
        final labels = find.text(zh ? '覆盖目标地址' : 'Override destination');
        expect(errors, findsNWidgets(3));
        expect(labels, findsNWidgets(3));
        for (var i = 0; i < 3; i++) {
          final error = tester.getRect(errors.at(i));
          final label = tester.getRect(labels.at(i));
          expect(error.overlaps(label), isFalse);
          if (width < 400) {
            expect(label.top - error.bottom, greaterThanOrEqualTo(12));
          } else {
            expect(label.left - error.right, greaterThanOrEqualTo(12));
          }
        }
        expect(tester.takeException(), isNull);
      });

      for (final version in ['0.5.1', '0.5.2']) {
        testWidgets(
          'complete alphabetical groups for $version at $width / $scale',
          (tester) async {
            final capture = GlobalKey();
            await tester.binding.setSurfaceSize(Size(width, 900));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.createTheme(AppTheme.defaultTheme, mode),
                home: Scaffold(
                  body: MediaQuery(
                    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: RepaintBoundary(
                        key: capture,
                        child: ProtocolDirectory(engineVersion: version),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final labels = tester
                .widgetList<Text>(
                  find.descendant(
                    of: find.byType(ProtocolDirectory),
                    matching: find.byType(Text),
                  ),
                )
                .map((text) => text.data!)
                .toList();
            final names = ConfigConverter.protocolsFor(version);
            expect(labels.contains('Tsubasa v2 (IP)'), version == '0.5.2');
            expect(
              labels.where((label) => label.length > 1),
              orderedEquals(names),
            );
            expect(
              labels.where((label) => label.length == 1),
              orderedEquals(names.map((name) => name[0]).toSet()),
            );
            final directory = tester.getRect(find.byType(ProtocolDirectory));
            for (final name in names) {
              final rect = tester.getRect(find.text(name));
              expect(rect.left, greaterThanOrEqualTo(directory.left));
              expect(rect.right, lessThanOrEqualTo(directory.right));
              expect(rect.bottom, lessThanOrEqualTo(directory.bottom));
            }
            if (scale == 1) {
              expect(directory.height, lessThan(width >= 900 ? 300 : 650));
            }
            expect(tester.takeException(), isNull);
            if (version == '0.5.1') {
              await captureTestUi(tester, capture, 'protocols-$width-$scale');
            }
          },
        );
      }
    }
  });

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
  skip-domain: ['Local Device', '+.skip.test']
  sniff:
    http: {ports: [80], override-destination: false}
    TLS: {ports: [443, 8443]}
rules: ['MATCH,DIRECT']
''';
    final warnings = <String>[];
    Map convert(GeneralSettings settings) => jsonDecode(
      ConfigConverter.convertClashYamlToJson(
        yaml,
        generalSettings: settings,
        onWarning: warnings.add,
      ),
    )['general']['sniffer'];
    final original = convert(GeneralSettings());
    expect(original['enable'], false);
    expect(original['skip-domain'], ['+.skip.test']);
    expect(warnings.single, contains('non-hostname device exclusions'));
    expect(warnings.single, isNot(contains('Local Device')));
    expect(
      () => const SnifferSettings().apply({
        'skip-domain': ['a**.test'],
      }),
      throwsFormatException,
    );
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
