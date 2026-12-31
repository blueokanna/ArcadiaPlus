import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/layout_preferences.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/screens/profiles_screen.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_transports.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/profile_webdav_dialog.dart';
import 'package:arcadiaplus/src/widgets/custom_node_editor.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_fonts.dart';

class _Profiles extends ChangeNotifier implements ProfilesProvider {
  @override
  final profiles = List.generate(
    3,
    (index) => ProfileConfig(
      id: '$index',
      name: '华为平板与手机共用的长名称订阅配置 $index',
      type: 'url',
      source: 'https://example.invalid/subscription',
      lastUpdated: DateTime(2026, 11, 11),
      expiresAt: DateTime(2027, 11, 11),
      usedTraffic: index * 1024,
      totalTraffic: index == 0 ? 0 : 512,
    ),
  );
  @override
  String get activeProfileId => '0';
  @override
  bool get isLoading => false;
  @override
  Future<void> loadProfiles() async {}
  @override
  ImportIssue? importIssue;
  @override
  int? importStatus;
  @override
  int? get importNodeNumber => importIssue == ImportIssue.vless ? 2 : null;
  @override
  VlessIssue? get importVlessIssue => VlessIssue.shortId;
  final urlImports = <String>[];
  final manualImports = <(String, String)>[];
  @override
  Future<bool> addProfileFromFile(
    String name,
    String filePath,
    String content, {
    bool localListeners = false,
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    expect(filePath, 'manual');
    expect(localListeners, isFalse);
    manualImports.add((name, content));
    return true;
  }

  bool offerPartial = false;
  bool? accepted;
  @override
  Future<bool> addProfileFromUrl(
    String name,
    String url, {
    ReviewPartialImport? review,
    RequestVpnLogin? login,
  }) async {
    urlImports.add(url);
    if (offerPartial) {
      accepted = await review!((
        kept: 4,
        skipped: 1,
        first: const InvalidVlessNode(5, VlessIssue.shortId),
      ));
      return accepted!;
    }
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(_Profiles profiles, {double scale = 1}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<ProfilesProvider>.value(value: profiles),
    ChangeNotifierProvider(create: (_) => LayoutPreferences()),
  ],
  child: MaterialApp(
    theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light),
    locale: const Locale('zh', 'CN'),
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
      child: child!,
    ),
    home: const ProfilesScreen(),
  ),
);

void main() {
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'custom nodes are local and the compact form supports paste and manual entry',
    (tester) async {
      final provider = _Profiles();
      addTearDown(provider.dispose);
      await tester.binding.setSurfaceSize(const Size(360, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app(provider));
      await tester.pumpAndSettle();
      Future<void> open() async {
        await tester.tap(find.byIcon(Icons.add).first);
        await tester.pumpAndSettle();
        final item = find.byIcon(Icons.tune_rounded).last;
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(find.byType(CustomNodeEditor), findsOneWidget);
      }

      Future<void> enter(String key, String text) async {
        final field = find.byKey(ValueKey('custom-$key'));
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await tester.pump();
      }

      await open();
      await enter('name', 'Office');
      await tester.tap(find.byKey(const ValueKey('custom-mode')));
      await tester.pumpAndSettle();
      final socks = find.text('SOCKS5').last;
      await tester.ensureVisible(socks);
      await tester.tap(socks);
      await tester.pumpAndSettle();
      await enter('server', 'edge.example');
      await enter('port', '1080');
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(provider.manualImports.single.$1, 'Office');
      expect(provider.manualImports.single.$2, contains('socks5'));
      expect(provider.urlImports, isEmpty);
      await open();
      await enter('name', 'Test');
      await enter('raw', 'socks5://proxy.example:1090');
      await tester.tap(find.byType(TextButton).last);
      await tester.pumpAndSettle();
      expect(provider.manualImports, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Add Profile reads the saved list and grid layouts', (
    tester,
  ) async {
    final profiles = _Profiles();
    addTearDown(profiles.dispose);
    await tester.pumpWidget(_app(profiles));
    await tester.pumpAndSettle();
    final settings = tester
        .element(find.byType(ProfilesScreen))
        .read<LayoutPreferences>();
    for (final layout in [ViewLayout.list, ViewLayout.grid]) {
      await settings.setLayout(LayoutPage.profileImport, layout);
      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      final url = tester.getCenter(find.byIcon(Icons.link_rounded));
      final file = tester.getCenter(find.byIcon(Icons.folder_open_outlined));
      if (layout == ViewLayout.list) {
        expect(url.dx, file.dx);
        expect(url.dy, lessThan(file.dy));
      } else {
        expect(url.dx, lessThan(file.dx));
        expect(url.dy, file.dy);
      }
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('scanned subscription is downloaded only after confirmation', (
    tester,
  ) async {
    final profiles = _Profiles();
    addTearDown(profiles.dispose);
    await tester.pumpWidget(_app(profiles));
    await tester.pumpAndSettle();

    const url = 'https://example.invalid/sub?token=private';
    Future<void> scan() async {
      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      final option = find.text('扫码导入');
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pop(ProfileQrPayload.parse(url));
      await tester.pumpAndSettle();
      expect(find.text('确认导入配置'), findsOneWidget);
      expect(
        find.textContaining('token=private', findRichText: true),
        findsNothing,
      );
      expect(profiles.urlImports, isEmpty);
    }

    await scan();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(profiles.urlImports, isEmpty);
    await scan();
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
    await tester.pumpAndSettle();
    expect(profiles.urlImports, [url]);
  });

  for (final accept in [false, true]) {
    testWidgets('partial subscription requires explicit review ($accept)', (
      tester,
    ) async {
      final profiles = _Profiles()..offerPartial = true;
      addTearDown(profiles.dispose);
      await tester.pumpWidget(_app(profiles));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从 URL 导入'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'https://example.invalid/sub?token=private',
      );
      await tester.tap(find.widgetWithText(FilledButton, '导入'));
      await tester.pumpAndSettle();
      expect(profiles.accepted, isNull);
      expect(find.text('仅导入其余 4 个节点？'), findsOneWidget);
      expect(
        find.textContaining('第 5 个节点的 VLESS 参数无效。REALITY 短 ID'),
        findsOneWidget,
      );
      expect(find.textContaining('将跳过 1 个 VLESS 节点'), findsOneWidget);
      expect(find.textContaining('token=private'), findsNothing);
      await tester.tap(find.text(accept ? '导入其余节点' : '取消'));
      await tester.pumpAndSettle();
      expect(profiles.accepted, accept);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (issue, status, message) in [
    (ImportIssue.webPage, null, '链接返回了网页'),
    (ImportIssue.vless, null, '第 2 个节点的 VLESS 参数无效'),
    (ImportIssue.encryptedDns, null, '严格 DNS 无法解析订阅服务器'),
    for (final code in [401, 403, 410])
      (ImportIssue.network, code, '拒绝访问（HTTP $code），请确认链接和订阅有效期'),
    (ImportIssue.network, 429, '订阅请求过于频繁，请稍后再试'),
    (ImportIssue.network, 503, '订阅服务器返回 HTTP 503'),
  ]) {
    testWidgets('URL import reports ${status ?? issue} privately', (
      tester,
    ) async {
      final profiles = _Profiles()
        ..importIssue = issue
        ..importStatus = status;
      addTearDown(profiles.dispose);
      await tester.pumpWidget(_app(profiles));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从 URL 导入'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'https://example.invalid/sub?token=private',
      );
      await tester.tap(find.widgetWithText(FilledButton, '导入'));
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
      expect(find.textContaining('token=private'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(320, 800),
    const Size(1200, 800),
    const Size(740, 360),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('profile layout and import panel at $size / $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final profiles = _Profiles();
        addTearDown(profiles.dispose);
        await tester.pumpWidget(_app(profiles, scale: scale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final progress in tester.widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )) {
          expect(progress.value, inInclusiveRange(0.0, 1.0));
        }
        final first = find.text(profiles.profiles[0].name);
        final second = find.text(profiles.profiles[1].name);
        if (size.width >= 840 && scale == 1) {
          expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
          expect(
            tester.getTopLeft(second).dx,
            greaterThan(tester.getTopLeft(first).dx),
          );
        }
        await tester.tap(find.byIcon(Icons.add).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byIcon(Icons.content_paste));
        expect(
          tester.getRect(find.byIcon(Icons.content_paste)).bottom,
          lessThan(size.height),
        );
        final webDav = find.text('从 WebDAV 导入');
        await tester.ensureVisible(webDav);
        await tester.tap(webDav);
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(ProfileWebDavDialog),
          matching: find.byType(TextField),
        );
        expect(fields, findsNWidgets(3));
        for (var i = 1; i < 3; i++) {
          expect(
            tester.getTopLeft(fields.at(i)).dy -
                tester.getBottomLeft(fields.at(i - 1)).dy,
            greaterThanOrEqualTo(16),
          );
        }
        expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
