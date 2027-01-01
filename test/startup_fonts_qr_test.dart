import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/main.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/font_settings_provider.dart';
import 'package:arcadiaplus/src/screens/profile_qr_screen.dart';
import 'package:arcadiaplus/src/screens/usage_notice_screen.dart';
import 'package:arcadiaplus/src/services/font_pack.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/theme/app_typography.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:zxing_lib/qrcode.dart';
import 'package:zxing_lib/zxing.dart';

import 'support/capture_ui.dart';

class _UnwritablePreferences extends InMemorySharedPreferencesStore {
  _UnwritablePreferences() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'only explicit confirmation survives a restart and language change',
    (tester) async {
      final dispatcher = tester.binding.platformDispatcher;
      addTearDown(dispatcher.clearLocalesTestValue);
      SharedPreferences.setMockInitialValues({});
      final entries = <bool>[];
      var exits = 0;
      Future<void> launch(Locale locale) async {
        await tester.pumpWidget(const SizedBox.shrink());
        dispatcher.localesTestValue = [locale, const Locale('de')];
        await tester.pumpWidget(
          UsageNoticeGate(
            onAccepted: ({required restored}) => entries.add(restored),
            onExit: () => exits++,
          ),
        );
        expect(find.byType(UsageNoticeScreen), findsNothing);
        await tester.pumpAndSettle();
      }

      await launch(const Locale('zh', 'CN'));
      expect(find.text('已知风险，继续'), findsOneWidget);
      await tester.ensureVisible(find.text('退出'));
      await tester.tap(find.text('退出'));
      expect(exits, 1);
      expect(entries, isEmpty);
      expect(await UsageNoticeGate.hasAcknowledgment(), isFalse);

      await launch(const Locale('zh', 'HK'));
      expect(find.text('已知風險，繼續'), findsOneWidget);
      await launch(
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      );
      expect(find.text('已知風險，繼續'), findsOneWidget);
      await launch(const Locale('fi', 'FI'));
      final confirm = find.text('I understand the risks');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(entries, [false]);
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(UsageNoticeGate.preferenceKey);
      expect(saved, isTrue);
      SharedPreferences.setMockInitialValues({
        UsageNoticeGate.preferenceKey: saved!,
      });
      await launch(const Locale('zh', 'CN'));
      expect(find.byType(UsageNoticeScreen), findsNothing);
      expect(entries, [false, true]);
      SharedPreferences.setMockInitialValues({});
      await launch(const Locale('en'));
      expect(find.byType(UsageNoticeScreen), findsOneWidget);
      expect(entries, [false, true]);
    },
  );

  testWidgets('every supported device language has its own notice', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearLocalesTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    dispatcher.textScaleFactorTestValue = 2;
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    final titles = <String>{};
    for (final locale in AppLocalizations.supportedLocales) {
      dispatcher.localesTestValue = [locale];
      await tester.pumpWidget(
        UsageNoticeGate(
          onAccepted: ({required restored}) => fail('Unexpected confirmation'),
          onExit: () {},
        ),
      );
      await tester.pumpAndSettle();
      final notice = find.byType(UsageNoticeScreen);
      expect(Localizations.localeOf(tester.element(notice)), locale);
      final heading = find
          .descendant(of: notice, matching: find.byType(Text))
          .first;
      expect(
        titles.add(tester.widget<Text>(heading).data!),
        isTrue,
        reason: locale.toString(),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a failed write leaves the notice open and permits retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = _UnwritablePreferences();
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    var accepted = false;
    await tester.pumpWidget(
      UsageNoticeGate(
        onAccepted: ({required restored}) => accepted = true,
        onExit: () {},
      ),
    );
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 2; attempt++) {
      final button = find.byType(FilledButton);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(accepted, isFalse);
      expect(await UsageNoticeGate.hasAcknowledgment(), isFalse);
      expect(
        tester
            .widget<UsageNoticeScreen>(find.byType(UsageNoticeScreen))
            .saveFailed,
        isTrue,
      );
    }
  });

  testWidgets('back cannot dismiss the notice or mount the application', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ArcadiaPlusBootstrap());
    await tester.pumpAndSettle();
    expect(find.byType(UsageNoticeScreen), findsOneWidget);
    expect(find.byType(ArcadiaPlusApp), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(UsageNoticeScreen), findsOneWidget);
    expect(AppMemoryPolicy.memory.value.residentBytes, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    expect(AppMemoryPolicy.memory.value.residentBytes, isNull);
    await tester.pumpWidget(const ArcadiaPlusBootstrap());
    await tester.pumpAndSettle();
    expect(AppMemoryPolicy.memory.value.residentBytes, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(find.byType(ArcadiaPlusApp), findsNothing);
  });

  testWidgets('system-font notice fits a narrow display with scaled text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    var accepted = false;
    var declined = false;
    final capture = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: UsageNoticeScreen.theme(Brightness.light),
        darkTheme: UsageNoticeScreen.theme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: RepaintBoundary(key: capture, child: child!),
        ),
        home: UsageNoticeScreen(
          onAccept: () => accepted = true,
          onExit: () => declined = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.byType(UsageNoticeScreen);
    expect(
      Theme.of(tester.element(notice)).textTheme.bodyLarge?.fontFamily,
      isNot('Google Sans Flex'),
    );
    expect(tester.takeException(), isNull);
    await captureTestUi(tester, capture, 'usage-notice');
    final exit = find.widgetWithText(OutlinedButton, 'Exit');
    await tester.ensureVisible(exit);
    await tester.tap(exit);
    expect(declined, isTrue);
    expect(accepted, isFalse);
    final consent = find.widgetWithText(FilledButton, 'I understand the risks');
    await tester.ensureVisible(consent);
    await tester.tap(consent);
    expect(accepted, isTrue);
  });

  testWidgets('profile QR screen offers a photo import on desktop', (
    tester,
  ) async {
    final capture = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light),
        home: RepaintBoundary(key: capture, child: const ProfileQrScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Choose photo'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await captureTestUi(tester, capture, 'profile-qr-photo');
  });

  test('a font ZIP preserves related faces and rejects a non-font entry', () {
    final regular = File('assets/fonts/HarmonyOS_Sans_Regular.ttf')
        .readAsBytesSync();
    final bold = File('assets/fonts/HarmonyOS_Sans_Bold.ttf').readAsBytesSync();
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('regular.ttf', regular))
      ..addFile(ArchiveFile.bytes('family/bold.ttf', bold))
      ..addFile(ArchiveFile.bytes('__MACOSX/._regular.ttf', [0]));
    final decoded = FontPack.decode(ZipEncoder().encodeBytes(archive));
    expect(decoded.faces.values.single, [regular, bold]);
    final remaining = regular.length + bold.length - 1;
    expect(
      () => FontPack.decode(
        ZipEncoder().encodeBytes(archive),
        remainingBytes: remaining,
      ),
      throwsA(isA<FontCapacityException>()),
    );
    expect(
      () => FontPack.decode(regular, remainingBytes: regular.length - 1),
      throwsA(isA<FontCapacityException>()),
    );
    archive.addFile(ArchiveFile.bytes('broken.otf', [1, 2, 3]));
    expect(
      () => FontPack.decode(ZipEncoder().encodeBytes(archive)),
      throwsFormatException,
    );
  });

  test(
    'a trim during launch keeps the imported pack without loading it',
    () async {
      final cache = PaintingBinding.instance.imageCache;
      AppMemoryPolicy.sample(cache, null, pressure: true);
      addTearDown(() => AppMemoryPolicy.configure(cache));
      final saved =
          '{"mode":"imported","name":"Private.ttf","id":"${'a' * 64}"}';
      SharedPreferences.setMockInitialValues({'appTypography': saved});
      final fonts = FontSettingsProvider();
      addTearDown(fonts.dispose);
      await fonts.ready;
      expect(fonts.mode, AppFontMode.system);
      expect(fonts.installedName, 'Private.ttf');
      expect(
        (await SharedPreferences.getInstance()).getString('appTypography'),
        saved,
      );
    },
  );

  test('the interface restores the selected font mode after restart', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = FontSettingsProvider();
    await settings.ready;
    expect(await settings.select(AppFontMode.harmony), isTrue);
    settings.dispose();

    final restored = FontSettingsProvider();
    addTearDown(restored.dispose);
    await restored.ready;
    expect(restored.mode, AppFontMode.harmony);
    expect(
      restored.typography(const Locale('zh', 'CN')).fallback.first,
      'HarmonyOS Sans SC',
    );
  });

  test('font selection affects controls as well as body text', () {
    final typography = AppTypography.mixed(traditional: true);
    final theme = AppTheme.createTheme(
      AppTheme.oceanTheme,
      Brightness.dark,
      typography: typography,
    );
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Google Sans Flex');
    expect(
      theme.textTheme.bodyMedium?.fontFamilyFallback?.first,
      'HarmonyOS Sans TC',
    );
    expect(
      theme.appBarTheme.titleTextStyle?.fontFamilyFallback?.first,
      'HarmonyOS Sans TC',
    );
  });

  test('Android photo scans keep cancellation, no code and distinct codes separate', () async {
    const channel = MethodChannel('com.arcadiaplus/appearance');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Object? response;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickProfileQr');
      expect(call.arguments, isNull);
      if (response case PlatformException error) throw error;
      return response;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await ProfileQrPhoto.pickAndroid(), isNull);
    response = <String>[];
    expect(await ProfileQrPhoto.pickAndroid(), isEmpty);
    const first = 'https://a.invalid/sub?one=2&one=3';
    const second = 'https://b.invalid/sub';
    response = [first, first, second, '', 'a' * 8193];
    expect(await ProfileQrPhoto.pickAndroid(), {first, second});
    response = PlatformException(code: 'limit');
    await expectLater(
      ProfileQrPhoto.pickAndroid(),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'decodes a QR code from a PNG without camera or network access',
    () async {
      const url = 'https://example.invalid/subscription?token=local';
      final matrix = QRCodeWriter().encode(url, BarcodeFormat.qrCode, 320, 320);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(Colors.white, BlendMode.src);
      final ink = Paint()..color = Colors.black;
      for (var y = 0; y < matrix.height; y++) {
        for (var x = 0; x < matrix.width; x++) {
          if (matrix.get(x, y)) {
            canvas.drawRect(
              Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1),
              ink,
            );
          }
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(matrix.width, matrix.height);
      try {
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        final value = await ProfileQrPhoto.read(Uint8List.sublistView(png));
        expect(value, url);
        expect(
          ProfileQrPayload.parse(value!)?.subscription?.host,
          'example.invalid',
        );
      } finally {
        image.dispose();
        picture.dispose();
      }
    },
  );

  test(
    'QR permits validated inline profiles and rejects other links and text',
    () {
      final inline = ProfileQrPayload.parse(
        'proxies: [{name: A, type: ss, server: node.invalid, port: 443, cipher: aes-128-gcm, password: local}]\nrules: ["MATCH,A"]',
      );
      expect(inline, isNotNull);
      expect(inline?.subscription, isNull);
      expect(
        ProfileQrPayload.parse(
          'https://a.invalid/path\nhttps://b.invalid/path',
        ),
        isNull,
      );
      expect(ProfileQrPayload.parse('file:///tmp/profile.yaml'), isNull);
      expect(ProfileQrPayload.parse('ordinary text'), isNull);
    },
  );

  test(
    'URL refresh defaults to 120 minutes and preserves explicit choices',
    () {
      final saved = <String, dynamic>{
        'id': 'a',
        'name': 'A',
        'type': 'url',
        'source': 'https://example.invalid',
      };
      final defaulted = ProfileConfig.fromJson(saved);
      expect(defaulted.autoUpdate, isTrue);
      expect(defaulted.autoUpdateInterval, 120);
      final customized = ProfileConfig.fromJson({
        ...saved,
        'autoUpdate': false,
        'autoUpdateInterval': 180,
      });
      expect(customized.autoUpdate, isFalse);
      expect(customized.autoUpdateInterval, 180);
      expect(
        ProfileConfig.fromJson({...saved, 'type': 'file'}).autoUpdate,
        isFalse,
      );
    },
  );
}
