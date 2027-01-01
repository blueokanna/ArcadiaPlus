import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/checkip.dart';
import 'package:arcadiaplus/src/services/exit_ip_service.dart';
import 'package:arcadiaplus/src/services/ip_probe_client.dart';

import 'dart:io';

import 'support/test_fonts.dart';

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/navigation_bar.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/screens/home_screen.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/rust/types.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/network_speed_card.dart';
import 'package:arcadiaplus/src/widgets/service_checks_card.dart';

// UI fixtures do not initialize a core, change OS proxy settings or use profiles.
class _DashboardState extends ChangeNotifier implements AppStateProvider {
  @override
  String? get serviceError => null;
  @override
  DomainFilterSettings get domainFilter =>
      const DomainFilterSettings.disabled();
  @override
  bool get isServiceRunning => false;
  @override
  bool get isLoading => false;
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

class _ShowcaseExit extends ExitIpController {
  _ShowcaseExit(String language) {
    const address = '203.0.113.42';
    final location = language == 'zh' ? '德国 · 法兰克福' : 'Frankfurt, Germany';
    final observations = CheckIpAssessment.fromSnapshot([
      address,
      {'ip': 0, 'ipData': 2, 'riskSnapshot': 3},
      {
        'ip': 0,
        'asn': 4,
        'ip_location': 5,
        'latitude': 6,
        'longitude': 7,
        'ip_type': 8,
        'asn_organization': 12,
      },
      {'ip': 0, 'risk_score': 9, 'risk_level': 10, 'confidence': 11},
      'AS64496',
      location,
      50.11,
      8.68,
      'hosting',
      22,
      'low',
      84,
      'Example Transit',
    ], InternetAddress(address))!;
    ipv4 = ExitIpReport(
      ip: address,
      source: 'CheckIP',
      countryCode: 'DE',
      checkedAt: DateTime.utc(2026, 12, 29, 10, 30),
    ).assessed(observations);
    ipv6 = ExitIpReport(
      ip: '2001:db8::42',
      source: 'IP.SB',
      checkedAt: DateTime.utc(2026, 12, 29, 10, 30),
    );
  }

  // Render a fixed report without opening a client or consulting DNS.
  @override
  void configure({
    required bool useProxy,
    required int port,
    ProbeListener? listener,
    required bool active,
    bool invalidate = false,
  }) {}
}

// Render current production widgets with an idle, offline state. These images
// document layout; they do not certify native networking or OS integration.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('CAPTURE_UI');
  const language = String.fromEnvironment(
    'SHOWCASE_LOCALE',
    defaultValue: 'en',
  );
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await loadAppFonts();
  });
  for (final (label, size, platform) in [
    ('android', const Size(412, 915), TargetPlatform.android),
    ('ios', const Size(390, 844), TargetPlatform.iOS),
    ('windows', const Size(1440, 960), TargetPlatform.windows),
    ('macos', const Size(1440, 960), TargetPlatform.macOS),
    ('linux', const Size(1440, 960), TargetPlatform.linux),
    ('tablet', const Size(1024, 1792), TargetPlatform.android),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('README $label $language ${brightness.name}', (tester) async {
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
              ChangeNotifierProvider(create: (_) => WallpaperProvider()),
              ChangeNotifierProvider<ExitIpController>(
                create: (_) => _ShowcaseExit(language),
              ),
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
              theme: AppTheme.withPetalBackdrop(
                AppTheme.createTheme(
                  AppTheme.defaultTheme,
                  brightness,
                ).copyWith(platform: platform),
              ),
              locale: Locale(language),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              // Use the same stationary first shape across all 24 captures.
              builder: (context, child) => RepaintBoundary(
                key: boundary,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: true),
                  child: WallpaperBackdrop(child: child!),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(PetalBackdrop), findsOneWidget);
        expect(find.byType(ServiceChecksCard), findsOneWidget);
        if (label == 'tablet') {
          final speed = find.byType(NetworkSpeedCard);
          expect(speed, findsOneWidget);
          expect(tester.getBottomRight(speed).dy, lessThan(size.height));
        }
        expect(
          tester
              .widget<AppNavigationBar>(find.byType(AppNavigationBar))
              .vertical,
          size.width >= 600 && label != 'tablet',
        );
        if (capture) {
          final checks = find.byType(ServiceChecksCard);
          final imageWidgets = find.descendant(
            of: checks,
            matching: find.byType(Image),
          );
          final checkContext = tester.element(checks);
          final brands = tester.widgetList<Image>(imageWidgets).toList();
          expect(brands, hasLength(8));
          final visibleImages = tester
              .widgetList<Image>(find.byType(Image))
              .toList();
          await tester.runAsync(() async {
            await Future.wait(
              visibleImages.map(
                (image) => precacheImage(image.image, checkContext),
              ),
            );
          });
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final file = File(
              'docs/images/$label-$language-${brightness.name}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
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
}
