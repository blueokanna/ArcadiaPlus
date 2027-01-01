import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/services/exit_ip_service.dart';
import 'package:arcadiaplus/src/services/ip_probe_client.dart';
import 'package:dio/dio.dart';

import 'dart:async';
import 'dart:io';

import 'support/test_fonts.dart';

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/navigation_bar.dart';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';
import 'package:arcadiaplus/src/services/storage_service.dart'
    show DnsSettings, TunDnsMode;
import 'package:arcadiaplus/src/widgets/android_capture_settings.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/screens/home_screen.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/rust/types.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/ip_assessment_card.dart';
import 'package:arcadiaplus/src/widgets/dashboard_surface.dart';
import 'package:arcadiaplus/src/widgets/network_speed_card.dart';
import 'package:arcadiaplus/src/widgets/quick_actions.dart';
import 'package:arcadiaplus/src/widgets/service_checks_card.dart';
import 'package:arcadiaplus/src/widgets/status_card.dart';
import 'package:arcadiaplus/src/widgets/routing_mode_selector.dart';
import 'package:arcadiaplus/src/widgets/traffic_summary_card.dart';

// UI fixtures do not initialize a core, change OS proxy settings or use profiles.
class _DashboardState extends ChangeNotifier implements AppStateProvider {
  int restarts = 0;
  final restartGate = Completer<void>();
  @override
  Future<void> restartService() {
    restarts++;
    return restartGate.future;
  }

  @override
  String? get serviceError => null;
  @override
  bool isServiceRunning = false;
  @override
  bool isLoading = false;
  @override
  DomainFilterSettings get domainFilter =>
      const DomainFilterSettings.disabled();
  @override
  ProbeListener? probeListener;
  @override
  ProxyMode get proxyMode => ProxyMode.rule;
  @override
  ProxyStatus? get proxyStatus => null;
  @override
  TrafficStats? get trafficStats => null;
  @override
  BigInt get currentDownloadSpeed => BigInt.zero;
  @override
  BigInt get currentUploadSpeed => BigInt.zero;
  @override
  Future<void> refreshStatus() async {}
  @override
  void retainLiveStats() {}
  @override
  void releaseLiveStats() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NetworkState extends ChangeNotifier implements NetworkSettingsProvider {
  @override
  bool get tunEnabled => false;
  @override
  bool get systemProxy => false;
  @override
  Future<void> refresh() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('CAPTURE_UI');
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await loadAppFonts();
  });

  Widget app(
    Widget child, {
    bool reduced = false,
    double scale = 1,
    Brightness brightness = Brightness.light,
  }) => MaterialApp(
    theme: AppTheme.createTheme(AppTheme.defaultTheme, brightness),
    home: MediaQuery(
      data: MediaQueryData(
        textScaler: TextScaler.linear(scale),
        disableAnimations: reduced,
      ),
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );

  // The rail widens at 1000 dp. Exercise both sides of the column threshold
  // with each rail width, including a window that needs room for larger type.
  const allLocales = bool.fromEnvironment('DASHBOARD_ALL_LOCALES');
  final locales = allLocales
      ? AppLocalizations.supportedLocales
      : const [Locale('zh', 'CN')];
  final variants = [
    for (final locale in locales)
      for (final brightness in Brightness.values) (locale, brightness),
  ];
  const landscape = Size(852, 393);
  for (final (size, platform, scale, paired) in [
    (const Size(320, 680), TargetPlatform.android, 2.0, false),
    (const Size(390, 844), TargetPlatform.android, 1.0, false),
    (const Size(599, 842), TargetPlatform.android, 1.0, false),
    (const Size(600, 842), TargetPlatform.android, 1.0, false),
    (const Size(800, 1280), TargetPlatform.android, 1.0, false),
    (landscape, TargetPlatform.iOS, 1.3, false),
    (const Size(875, 1256), TargetPlatform.android, 1.0, false),
    (const Size(876, 1256), TargetPlatform.android, 1.0, true),
    (const Size(963, 1256), TargetPlatform.android, 1.0, true),
    (const Size(964, 1256), TargetPlatform.android, 1.0, true),
    (const Size(1024, 1792), TargetPlatform.android, 1.0, true),
    (const Size(1032, 1376), TargetPlatform.iOS, 1.0, true),
    (const Size(1000, 900), TargetPlatform.windows, 1.0, false),
    (const Size(1099, 980), TargetPlatform.windows, 1.0, false),
    (const Size(1100, 980), TargetPlatform.windows, 1.0, true),
    (const Size(1280, 800), TargetPlatform.android, 1.0, true),
    (const Size(1440, 960), TargetPlatform.windows, 1.0, true),
    (const Size(1537, 1040), TargetPlatform.windows, 1.5, false),
    (const Size(1538, 1040), TargetPlatform.windows, 1.5, true),
    (const Size(1600, 1040), TargetPlatform.windows, 1.6, false),
  ]) {
    for (final (locale, brightness) in variants) {
      final name = 'expressive shell $size $brightness $locale';
      testWidgets(name, (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        debugDefaultTargetPlatformOverride = platform;
        final previousShadows = debugDisableShadows;
        if (capture) debugDisableShadows = false;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        addTearDown(() => debugDisableShadows = previousShadows);
        final state = _DashboardState();
        final network = _NetworkState();
        final settings = GeneralSettingsProvider();
        final boundary = GlobalKey();
        final router = GoRouter(
          routes: [
            ShellRoute(
              builder: (_, _, child) => AdaptiveScaffold(body: child),
              routes: [
                GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
                for (final path in [
                  '/proxies',
                  '/profiles',
                  '/connections',
                  '/logs',
                  '/settings',
                ])
                  GoRoute(
                    path: path,
                    builder: (_, _) => Center(child: Text(path)),
                  ),
              ],
            ),
          ],
        );
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => ExitIpController()),
              ChangeNotifierProvider<AppStateProvider>.value(value: state),
              ChangeNotifierProvider<NetworkSettingsProvider>.value(
                value: network,
              ),
              ChangeNotifierProvider<GeneralSettingsProvider>.value(
                value: settings,
              ),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              theme: AppTheme.createTheme(
                AppTheme.defaultTheme,
                brightness,
              ).copyWith(platform: platform),
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  highContrast: scale > 1,
                  padding: size == landscape
                      ? const EdgeInsets.only(left: 44, right: 16, bottom: 12)
                      : EdgeInsets.zero,
                ),
                child: RepaintBoundary(key: boundary, child: child!),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<AppNavigationBar>(find.byType(AppNavigationBar))
              .vertical,
          size.width >= 600 &&
              (platform == TargetPlatform.windows || size.height <= size.width),
        );
        final home = tester.getRect(find.byType(HomeScreen));
        if (size == landscape) {
          expect(home.left, 44 + 88);
          expect(home.right, size.width - 16);
        }
        final status = tester.getRect(find.byType(StatusCard));
        if (paired) {
          final traffic = tester.getRect(find.byType(TrafficSummaryCard));
          expect(status.right, lessThan(home.center.dx));
          expect(traffic.left, greaterThan(home.center.dx));
          expect(traffic.right, lessThanOrEqualTo(home.right));
        } else {
          expect(status.center.dx, closeTo(home.center.dx, 1));
        }
        if (capture && locale == const Locale('zh', 'CN')) {
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final file = File(
              '.dart_tool/ui-previews/expressive-shell-${size.width.toInt()}-${brightness.name}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
        final speed = find.byType(NetworkSpeedCard);
        if (size == const Size(1440, 960)) {
          expect(tester.getTopLeft(speed).dy, lessThan(size.height));
        }
        final scroll = find
            .descendant(
              of: find.byKey(const PageStorageKey('home-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(speed, 180, scrollable: scroll);
        await tester.pumpAndSettle();
        final card = tester.getRect(speed);
        expect(card.left, greaterThanOrEqualTo(home.left));
        expect(card.right, lessThanOrEqualTo(home.right));
        expect(card.left > home.center.dx, paired);
        final position = tester.state<ScrollableState>(scroll).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(tester.getBottomRight(speed).dy, lessThanOrEqualTo(home.bottom));
        position.jumpTo(0);
        await tester.pumpAndSettle();
        final toggle = find.byKey(const ValueKey('service-toggle'));
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(
          router.routerDelegate.currentConfiguration.uri.path,
          '/profiles',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        state.dispose();
        network.dispose();
        settings.dispose();
        router.dispose();
        debugDefaultTargetPlatformOverride = null;
        debugDisableShadows = previousShadows;
      });
    }
  }

  for (final width in [320.0, 480.0, 1200.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'traffic totals remain visible without horizontal clipping at $width / $scale',
        (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            app(
              TrafficSummaryCard(
                stats: TrafficStats(
                  upload: BigInt.from(4096),
                  download: BigInt.from(8192),
                  uploadSpeed: BigInt.zero,
                  downloadSpeed: BigInt.zero,
                  directUpload: BigInt.from(1024),
                  directDownload: BigInt.from(2048),
                  proxyUpload: BigInt.from(3072),
                  proxyDownload: BigInt.from(6144),
                ),
              ),
              scale: scale,
            ),
          );
          await tester.pump();
          for (final label in [
            'Download',
            'Upload',
            'Direct traffic',
            'Proxy traffic',
          ]) {
            final finder = find.textContaining(label, findRichText: true);
            expect(finder, findsOneWidget);
            final bounds = tester.getRect(finder);
            expect(bounds.left, greaterThanOrEqualTo(16));
            expect(bounds.right, lessThanOrEqualTo(width - 16));
          }
          expect(
            find.textContaining('3.0 KB', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.textContaining('9.0 KB', findRichText: true),
            findsOneWidget,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('status announces stopping and disables duplicate actions', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      app(
        StatusCard(
          isRunning: false,
          isLoading: false,
          onStartStop: () => taps++,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('service-toggle')));
    expect(taps, 1);
    await tester.pumpWidget(
      app(
        StatusCard(isRunning: true, isLoading: true, onStartStop: () => taps++),
        reduced: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Stopping...'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('service-toggle')))
          .onPressed,
      isNull,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'unconfirmed VPN status keeps stop available without claiming it is running',
    (tester) async {
      var stopped = false;
      await tester.pumpWidget(
        app(
          StatusCard(
            isRunning: true,
            isLoading: false,
            statusUnavailable: true,
            onStartStop: () => stopped = true,
          ),
        ),
      );
      expect(find.text('VPN status unavailable'), findsOneWidget);
      expect(find.text('Running'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('service-toggle')));
      expect(stopped, isTrue);
      await tester.pumpWidget(
        app(StatusCard(isRunning: true, isLoading: false, onStartStop: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.text('VPN status unavailable'), findsNothing);
      expect(find.text('Running'), findsOneWidget);
    },
  );

  testWidgets('running state settles without a permanent animation ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(StatusCard(isRunning: true, isLoading: false, onStartStop: () {})),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the primary button changes corners during a cancellable press', (
    tester,
  ) async {
    var starts = 0;
    await tester.pumpWidget(
      app(
        StatusCard(
          isRunning: false,
          isLoading: false,
          onStartStop: () => starts++,
        ),
      ),
    );
    final button = find.byKey(const ValueKey('service-toggle'));
    ShapeBorder? shape() =>
        tester.widget<FilledButton>(button).style!.shape!.resolve({});
    final rest = shape();
    final press = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(shape(), isNot(rest));
    await press.cancel();
    await tester.pumpAndSettle();
    expect(shape(), rest);
    expect(starts, 0);
  });

  testWidgets('service control supports keyboard activation', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      app(
        StatusCard(
          isRunning: false,
          isLoading: false,
          onStartStop: () => taps++,
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets(
    'all three routing modes are reachable and pending selection is disabled',
    (tester) async {
      var mode = ProxyMode.rule;
      await tester.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, setState) => RoutingModeSelector(
              mode: mode,
              onChanged: (next) => setState(() => mode = next),
            ),
          ),
        ),
      );
      for (final (label, value) in [
        ('Direct Mode', ProxyMode.direct),
        ('Global Proxy', ProxyMode.global),
        ('Rule Mode', ProxyMode.rule),
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(mode, value);
      }
      await tester.pumpWidget(app(RoutingModeSelector(mode: mode)));
      final buttons = tester.widgetList<TextButton>(
        find.descendant(
          of: find.byType(RoutingModeSelector),
          matching: find.byType(TextButton),
        ),
      );
      expect(buttons, hasLength(3));
      expect(buttons.every((button) => button.onPressed == null), isTrue);
    },
  );

  testWidgets('strict DNS options fit phone widths and respect text scaling', (
    tester,
  ) async {
    final state = _DashboardState();
    final saved = <DnsSettings>[];
    final dns = DnsSettingsProvider(
      read: () async => DnsSettings(requireEncryptedDns: true),
      write: (next) async => saved.add(next),
    );
    addTearDown(dns.dispose);
    addTearDown(state.dispose);
    Widget settings(double scale) => app(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppStateProvider>.value(value: state),
          ChangeNotifierProvider.value(value: dns),
        ],
        child: const SizedBox(
          width: 370,
          child: AndroidCaptureSettings(busy: false, root: false),
        ),
      ),
      scale: scale,
    );
    await tester.pumpWidget(settings(1));
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNothing);
    expect(find.text('SolidTCP'), findsOneWidget);
    double y(String label) => tester.getCenter(find.text(label)).dy;
    expect(y('Native'), y('Hijack'));
    for (final label in ['Auto', 'Disabled']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(saved, isEmpty);
    await tester.tap(find.text('Native'));
    await tester.pumpAndSettle();
    expect(saved.single.tunDnsMode, TunDnsMode.native);
    await tester.pumpWidget(settings(2));
    await tester.pumpAndSettle();
    expect(y('Native'), lessThan(y('Hijack')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('VPN mode changes wait for storage and reconnect only once', (
    tester,
  ) async {
    final state = _DashboardState()..isServiceRunning = true;
    final gate = Completer<void>();
    final writes = <TunDnsMode>[];
    final dns = DnsSettingsProvider(
      read: () async => DnsSettings(tunDnsMode: TunDnsMode.hijack),
      write: (next) async {
        writes.add(next.tunDnsMode);
        if (writes.length == 1) throw StateError('storage unavailable');
        await gate.future;
      },
    );
    addTearDown(dns.dispose);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      app(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppStateProvider>.value(value: state),
            ChangeNotifierProvider.value(value: dns),
          ],
          child: const AndroidCaptureSettings(busy: false, root: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Native'));
    await tester.pumpAndSettle();
    expect(find.textContaining('storage unavailable'), findsOneWidget);
    expect(state.restarts, 0);
    expect(dns.settings.tunDnsMode, TunDnsMode.hijack);

    await tester.tap(find.text('Native'));
    await tester.tap(find.text('Native'));
    await tester.pump();
    expect(dns.isSaving, isTrue);
    expect(state.restarts, 0);
    gate.complete();
    await tester.pumpAndSettle();
    expect(dns.settings.tunDnsMode, TunDnsMode.native);
    await tester.tap(find.text('Hijack'));
    await tester.pump();
    expect(writes, [TunDnsMode.native, TunDnsMode.native]);
    expect(state.restarts, 1);
    state.restartGate.complete();
    await tester.pumpAndSettle();
    expect(dns.saveError, isNull);
    expect(state.restarts, 1);
  });

  testWidgets('iOS reports the running local proxy without a tunnel', (
    tester,
  ) async {
    final state = _DashboardState()..isServiceRunning = true;
    final network = _NetworkState();
    addTearDown(state.dispose);
    addTearDown(network.dispose);
    await tester.pumpWidget(
      app(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppStateProvider>.value(value: state),
            ChangeNotifierProvider<NetworkSettingsProvider>.value(
              value: network,
            ),
          ],
          child: const QuickActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('capture-summary'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Local proxy')),
      findsOneWidget,
    );
    expect(find.text('VPN Proxy'), findsNothing);
    expect(
      find.descendant(of: card, matching: find.byIcon(Icons.check_rounded)),
      findsOneWidget,
    );
    expect(find.byType(Switch), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('reduced motion stack details and Root capture follow state', (
    tester,
  ) async {
    final state = _DashboardState();
    final dns = DnsSettingsProvider(read: () async => DnsSettings());
    addTearDown(dns.dispose);
    addTearDown(state.dispose);
    Widget panel(bool root) => app(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppStateProvider>.value(value: state),
          ChangeNotifierProvider.value(value: dns),
        ],
        child: SizedBox(
          width: 288,
          child: AndroidCaptureSettings(busy: false, root: root),
        ),
      ),
      scale: 2,
      reduced: true,
    );
    await tester.pumpWidget(panel(false));
    await tester.pumpAndSettle();
    void checkStackButton(bool expanded) {
      final node = tester.getSemantics(find.text('SolidTCP'));
      expect(
        node,
        isSemantics(
          label: 'Network stack\nSolidTCP',
          isButton: true,
          hasTapAction: true,
          hasExpandedState: true,
          isExpanded: expanded,
        ),
      );
      expect(node.rect.height, greaterThanOrEqualTo(48));
      expect(
        node.rect.height,
        lessThan(tester.getSize(find.byType(AndroidCaptureSettings)).height),
      );
    }

    final details = find.textContaining('TCP, UDP and DNS');
    expect(details, findsNothing);
    checkStackButton(false);
    await tester.tap(find.text('SolidTCP'));
    await tester.pump();
    expect(details, findsOneWidget);
    checkStackButton(true);
    expect(
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration,
      Duration.zero,
    );
    await tester.tap(find.text('Network stack'));
    await tester.pumpAndSettle();
    expect(details, findsNothing);
    checkStackButton(false);
    await tester.pumpWidget(panel(true));
    await tester.pumpAndSettle();
    expect(find.text('Root capture'), findsOneWidget);
    expect(find.text('SolidTCP'), findsNothing);
    expect(find.text('Native'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home route resumes the chosen proxy only for an unchanged profile',
    (tester) async {
      final state = _DashboardState()..isServiceRunning = true;
      final network = _NetworkState();
      final settings = GeneralSettingsProvider();
      addTearDown(state.dispose);
      addTearDown(network.dispose);
      addTearDown(settings.dispose);
      var attempts = 0;
      final diagnostics = DashboardDiagnostics(
        proxyTags: () async => ['first', 'second'],
        coreFactory: () {
          attempts++;
          throw StateError('offline');
        },
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ExitIpController()),
            ChangeNotifierProvider<AppStateProvider>.value(value: state),
            ChangeNotifierProvider<NetworkSettingsProvider>.value(
              value: network,
            ),
            ChangeNotifierProvider.value(value: settings),
          ],
          child: MaterialApp(
            navigatorObservers: [routeObserver],
            home: HomeScreen(createDiagnostics: () => diagnostics),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.scrollUntilVisible(find.text('Test proxy'), 170);
      await tester.pump(const Duration(milliseconds: 500));
      for (final reload in [true, false]) {
        await tester.ensureVisible(find.text('Test proxy'));
        await tester.tap(find.text('Test proxy'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('first'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Sec');
        await tester.pump();
        expect(find.text('first'), findsNothing);
        if (reload) ProxySelectionEvents.applied('profile-reloaded');
        await tester.tap(find.text('second'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(attempts, reload ? 0 : 1);
        expect(diagnostics.canMeasureProxy, isTrue);
      }
      expect(diagnostics.reading(SpeedPath.proxy).tag, 'second');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('dashboard uses direct probes only when stopped and ready', (
    tester,
  ) async {
    final state = _DashboardState();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 520);
    addTearDown(tester.view.reset);
    final requests = <(bool, int)>[];
    final exit = ExitIpController(
      clientFactory: (useProxy, port) {
        requests.add((useProxy, port));
        return Dio();
      },
    );
    final settings = GeneralSettingsProvider();
    final network = _NetworkState();
    addTearDown(state.dispose);
    addTearDown(exit.dispose);
    addTearDown(settings.dispose);
    addTearDown(network.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: exit),
          ChangeNotifierProvider<AppStateProvider>.value(value: state),
          ChangeNotifierProvider<NetworkSettingsProvider>.value(value: network),
          ChangeNotifierProvider.value(value: settings),
        ],
        child: MaterialApp(home: const HomeScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(requests, isEmpty);
    await tester.scrollUntilVisible(find.byType(IpAssessmentCard), 190);
    await tester.pump(const Duration(milliseconds: 400));
    expect(requests, [(false, 0)]);
    expect(find.byType(IpAssessmentCard), findsOneWidget);
    requests.clear();

    state.isServiceRunning = true;
    state.notifyListeners();
    await tester.pump(const Duration(seconds: 1));
    expect(requests, isEmpty);

    state.probeListener = (host: '::1', port: 7891, user: null, password: null);
    state.isLoading = true;
    state.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(requests, isEmpty);

    state.isLoading = false;
    state.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(requests, [(true, 7891)]);
    expect(find.byType(IpAssessmentCard), findsOneWidget);

    state.isServiceRunning = false;
    state.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(requests, [(true, 7891), (false, 0)]);
    expect(find.byType(IpAssessmentCard), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [320.0, 430.0, 800.0, 1200.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('dashboard layout $width ${brightness.name}', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 1000);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = _DashboardState();
        final network = _NetworkState();
        final settings = GeneralSettingsProvider();
        final boundary = GlobalKey();
        final scale = width == 320 ? 2.0 : 1.0;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => ExitIpController()),
              ChangeNotifierProvider<AppStateProvider>.value(value: state),
              ChangeNotifierProvider<NetworkSettingsProvider>.value(
                value: network,
              ),
              ChangeNotifierProvider<GeneralSettingsProvider>.value(
                value: settings,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.createTheme(AppTheme.defaultTheme, brightness),
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 1000),
                  textScaler: TextScaler.linear(scale),
                ),
                child: RepaintBoundary(
                  key: boundary,
                  child: const HomeScreen(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        final connection = find.byType(StatusCard);
        final controls = find.byType(QuickActions);
        final services = find.byType(ServiceChecksCard);
        final traffic = find.byType(TrafficSummaryCard);
        expect(
          tester.getTopLeft(connection).dy,
          lessThan(tester.getTopLeft(controls).dy),
        );
        await tester.scrollUntilVisible(services, 100);
        expect(find.descendant(of: controls, matching: services), findsNothing);
        if (width == 1200) {
          final actionSurface = find.ancestor(
            of: controls,
            matching: find.byType(DashboardSurface),
          );
          final serviceSurface = find.descendant(
            of: services,
            matching: find.byType(DashboardSurface),
          );
          final actions = tester.getRect(actionSurface);
          final checks = tester.getRect(serviceSurface);
          expect(actions.top, checks.top);
          expect(actions.bottom, checks.bottom);
          expect(actions.right, lessThan(checks.left));
        }
        await tester.scrollUntilVisible(traffic, 160);
        final exit = find.byType(IpAssessmentCard);
        await tester.scrollUntilVisible(exit, 120);
        expect(
          tester.getTopLeft(traffic).dy,
          lessThan(tester.getTopLeft(exit).dy),
        );
        final speedTest = find.byType(NetworkSpeedCard);
        // Both widgets can be mounted while the last card enters the viewport.
        await tester.scrollUntilVisible(speedTest, 100);
        expect(speedTest, findsOneWidget);
        expect(find.text('Test direct'), findsOneWidget);
        expect(find.text('Test proxy'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 1600));
        await tester.pumpAndSettle();
        if (capture) {
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            try {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                '.dart_tool/ui-previews/dashboard-${width.toInt()}-${brightness.name}.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(png!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        state.dispose();
        network.dispose();
        settings.dispose();
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('Chinese controls preserve readable layout at scale $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StatusCard(
                      isRunning: true,
                      isLoading: false,
                      onStartStop: () {},
                    ),
                    const SizedBox(height: 24),
                    RoutingModeSelector(
                      mode: ProxyMode.rule,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('primary control meets touch target and contrast guidelines', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        app(StatusCard(isRunning: false, isLoading: false, onStartStop: () {})),
      );
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    } finally {
      handle.dispose();
    }
  });

  testWidgets(
    'traffic readouts update directly without scheduling a transition',
    (tester) async {
      Widget traffic(bool running) => app(
        TrafficSummaryCard(
          stats: TrafficStats(
            directUpload: BigInt.zero,
            directDownload: BigInt.zero,
            proxyUpload: BigInt.zero,
            proxyDownload: BigInt.zero,
            upload: BigInt.zero,
            download: BigInt.zero,
            uploadSpeed: BigInt.zero,
            downloadSpeed: BigInt.from(2048),
          ),
          running: running,
        ),
      );
      await tester.pumpWidget(traffic(false));
      expect(find.text('2.0 KB/s'), findsNothing);
      await tester.pumpWidget(traffic(true));
      expect(find.text('2.0 KB/s'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );
}
