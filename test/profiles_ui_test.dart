import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/layout_preferences.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/screens/profiles_screen.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/custom_node.dart';
import 'package:arcadiaplus/src/widgets/manual_nodes_sheet.dart';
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
  List<String>? order;
  bool rejectNextOrder = false;
  @override
  Future<bool> saveProfileOrder(List<String> ids) async {
    if (rejectNextOrder) {
      rejectNextOrder = false;
      return false;
    }
    order = ids;
    return true;
  }

  @override
  bool get isLoading => false;
  @override
  Future<void> loadProfiles() async {}
  @override
  ImportIssue? importIssue;
  @override
  int? importStatus;
  @override
  int unverifiedNodes = 0;
  @override
  String? error;
  @override
  Future<bool> updateProfile(String id, {RequestVpnLogin? login}) async => true;
  @override
  int? get importNodeNumber => importIssue == ImportIssue.vless ? 2 : null;
  @override
  VlessIssue? get importVlessIssue => VlessIssue.shortId;
  final urlImports = <String>[];
  final manualImports = <(String, String)>[];
  bool rejectNextManual = false;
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
    if (rejectNextManual) {
      rejectNextManual = false;
      importIssue = ImportIssue.storage;
      return false;
    }
    importIssue = null;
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
    return unverifiedNodes > 0;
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

Future<void> _dragFirstRowToEnd(WidgetTester tester) async {
  final handles = find.byType(ReorderableDragStartListener);
  final first = tester.getCenter(handles.first);
  final last = tester.getCenter(handles.last);
  final rowHeight = tester.getCenter(handles.at(1)).dy - first.dy;
  await tester.timedDragFrom(
    first,
    Offset(0, last.dy - first.dy + rowHeight * 1.5),
    const Duration(milliseconds: 300),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'manual drafts prefill the protocol form and cancel without saving',
    (tester) async {
      ManualNode make(String name) => ManualNodes.read(
        CustomNode.compose(
          NodeKind.socks5,
          {
            'name': name,
            'server': 'edge.example',
            'port': '1080',
            'username': 'user',
            'password': 'fixture',
          },
          tls: false,
          network: 'tcp',
          vision: false,
          fingerprint: '',
        ),
      ).single;
      final nodes = [make('One'), make('Two')];
      var saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => ManualNodesSheet(
                    nodes: nodes,
                    save: (_) async {
                      saves++;
                      return true;
                    },
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('One'));
      await tester.pumpAndSettle();
      TextField field(String key) =>
          tester.widget<TextField>(find.byKey(ValueKey('custom-$key')));
      expect(field('server').controller!.text, 'edge.example');
      expect(field('password').obscureText, isTrue);
      expect(find.byKey(const ValueKey('custom-raw')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await _dragFirstRowToEnd(tester);
      expect(
        tester.getTopLeft(find.text('Two')).dy,
        lessThan(tester.getTopLeft(find.text('One')).dy),
      );
      await tester.tap(find.byTooltip('Node actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('One')).dy,
        lessThan(tester.getTopLeft(find.text('Two')).dy),
      );
      await tester.tap(find.byTooltip('Node actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Two'), findsNothing);
      await tester.tap(find.byTooltip('Node actions'));
      await tester.pumpAndSettle();
      final deleteItem = find.ancestor(
        of: find.text('Delete'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      );
      expect(tester.widget<PopupMenuItem>(deleteItem).enabled, isFalse);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(nodes.length, 2);
      expect(saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reordering profiles uses a cancellable draft and stable IDs', (
    tester,
  ) async {
    final provider = _Profiles();
    addTearDown(provider.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(provider));
    await tester.pumpAndSettle();
    for (final save in [false, true]) {
      await tester.tap(find.byKey(const ValueKey('profile-order')));
      await tester.pumpAndSettle();
      if (save) {
        await _dragFirstRowToEnd(tester);
      } else {
        await tester.tap(find.byTooltip('下移').first);
      }
      await tester.pumpAndSettle();
      expect(provider.profiles.first.id, '0');
      expect(provider.order, isNull);
      if (save) {
        provider.rejectNextOrder = true;
        await tester.tap(find.byKey(const ValueKey('save-profile-order')));
        await tester.pumpAndSettle();
        expect(find.textContaining('顺序未保存'), findsOneWidget);
        expect(provider.order, isNull);
        await tester.tap(find.byKey(const ValueKey('save-profile-order')));
      } else {
        await tester.tap(find.byIcon(Icons.close_rounded).last);
      }
      await tester.pumpAndSettle();
    }
    expect(provider.order, ['1', '2', '0']);
    expect(provider.activeProfileId, '0');
  });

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

      Future<void> selectMode(String label, double delta) async {
        final mode = find.byKey(const ValueKey('custom-mode'));
        await tester.ensureVisible(mode);
        await tester.tap(mode);
        await tester.pumpAndSettle();
        // The dropdown builds a window around the current selection. A row
        // outside that window needs scrolling before it has an element.
        final menu = find.byType(ListView).last;
        final option = find.descendant(of: menu, matching: find.text(label));
        await tester.scrollUntilVisible(
          option,
          delta,
          scrollable: find
              .descendant(of: menu, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await open();
      await enter('name', 'Office');
      await selectMode('SOCKS5', 120);
      await enter('server', 'edge.example');
      await enter('port', '1080');
      await selectMode('分享链接 / YAML / JSON / .ovpn', -120);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('custom-raw')))
            .controller!
            .text,
        contains('edge.example'),
      );
      await selectMode('SOCKS5', 120);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('custom-port')))
            .controller!
            .text,
        '1080',
      );
      provider.rejectNextManual = true;
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(find.byType(CustomNodeEditor), findsOneWidget);
      expect(provider.manualImports, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('custom-port')))
            .controller!
            .text,
        '1080',
      );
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

  testWidgets('refresh reports both TLS risk and stale rule sets', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..unverifiedNodes = 2
      ..error = 'Some rule sets could not be updated.';
    addTearDown(profiles.dispose);
    await tester.pumpWidget(_app(profiles));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.refresh).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('部分规则集未能刷新'), findsOneWidget);
    expect(find.textContaining('原配置中有 2 个节点跳过 TLS 证书校验'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (issue, status, message) in [
    (null, null, '原配置中有 2 个节点跳过 TLS 证书校验，无法验证服务器身份'),
    (ImportIssue.nodeTls, null, '节点或插件的 TLS 校验选项不受支持'),
    (ImportIssue.webPage, null, '链接返回了网页'),
    (ImportIssue.vless, null, '第 2 个节点的 VLESS 参数无效'),
    (ImportIssue.encryptedDns, null, '严格 DNS 无法解析订阅服务器'),
    for (final code in [401, 403, 410])
      (ImportIssue.network, code, '拒绝访问（HTTP $code），请确认链接和订阅有效期'),
    (ImportIssue.network, 429, '订阅请求过于频繁，请稍后再试'),
    (ImportIssue.network, 503, '订阅服务器返回 HTTP 503'),
  ]) {
    testWidgets(
      'URL import reports ${status ?? issue ?? 'TLS risk'} privately',
      (tester) async {
        final profiles = _Profiles()
          ..unverifiedNodes = issue == null ? 2 : 0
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
      },
    );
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
