import 'dart:async';
import 'dart:io' show Platform, exit;
import 'dart:ui' show AppExitType;

import 'package:arcadia_expressive/material.dart';

import 'src/services/exit_ip_service.dart';
import 'src/services/cache_maintenance.dart';
import 'src/theme/app_motion.dart';
import 'src/widgets/spring_motion.dart';

import 'package:arcadiaplus/src/widgets/app_motion_scope.dart';
import 'package:arcadiaplus/src/theme/app_typography.dart';
import 'package:flutter/services.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/utils/app_render_policy.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/theme_provider.dart';
import 'package:arcadiaplus/src/providers/layout_preferences.dart';
import 'package:arcadiaplus/src/providers/navigation_preferences.dart';
import 'package:arcadiaplus/src/providers/font_settings_provider.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/providers/locale_provider.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/update_provider.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/ohos_preferences.dart';
import 'package:arcadiaplus/src/screens/home_screen.dart';
import 'package:arcadiaplus/src/screens/settings_screen.dart';
import 'package:arcadiaplus/src/screens/connections_screen.dart';
import 'package:arcadiaplus/src/screens/logs_screen.dart';
import 'package:arcadiaplus/src/screens/network_settings_screen.dart';
import 'package:arcadiaplus/src/screens/dns_settings_screen.dart';
import 'package:arcadiaplus/src/screens/sniffer_settings_screen.dart';
import 'package:arcadiaplus/src/screens/age_key_screen.dart';
import 'package:arcadiaplus/src/screens/basic_config_screen.dart';
import 'package:arcadiaplus/src/screens/advanced_config_screen.dart';
import 'package:arcadiaplus/src/screens/rules_screen.dart';
import 'package:arcadiaplus/src/screens/proxies_screen.dart';
import 'package:arcadiaplus/src/screens/about_screen.dart';
import 'package:arcadiaplus/src/screens/wallpaper_screen.dart';
import 'package:arcadiaplus/src/screens/navigation_appearance_screen.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/rust_init_error_dialog.dart';
import 'package:arcadiaplus/src/widgets/update_prompt.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/device_info_utils.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/page_transitions.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/screens/profiles_screen.dart';
import 'package:arcadiaplus/src/screens/usage_notice_screen.dart';
import 'package:go_router/go_router.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (PlatformUtils.isOHOS) OhosPreferences.register();
  if (Platform.isAndroid) _registerAndroidCommands();
  _showUi();
}

// The Android runtime can attach an Activity to a headless engine. Commands
// that use profiles require the same saved acknowledgment as a foreground launch.
@pragma('vm:entry-point')
void androidServiceMain() {
  WidgetsFlutterBinding.ensureInitialized();
  _registerAndroidCommands();
}

final _storageReady = StorageService.instance.init();
final _androidState = AppStateProvider();
bool _uiMounted = false;
bool _usageAcknowledged = false;
const _androidCommands = MethodChannel('com.arcadiaplus/runtime');

void _registerAndroidCommands() {
  _androidCommands.setMethodCallHandler((call) async {
    if (call.method == 'showUi') {
      if (_uiMounted && _usageAcknowledged) {
        unawaited(_androidState.restoreAndroidRootCapture());
      }
      _showUi();
      return true;
    }
    if (!_usageAcknowledged && !await UsageNoticeGate.hasAcknowledgment()) {
      return false;
    }
    await _storageReady;
    if (!await NativeCoreService.instance.initialize()) return false;
    return switch (call.method) {
      'connect' => await _androidState.startService(),
      'refreshRules' => await _androidState.refreshStoredRuleSets(),
      _ => throw MissingPluginException(call.method),
    };
  });
  unawaited(
    _androidCommands.invokeMethod<bool>('ready').then((show) {
      if (show == true) _showUi();
    }),
  );
}

void _showUi() {
  if (_uiMounted) return;
  _uiMounted = true;
  runApp(const ArcadiaPlusBootstrap());
}

class ArcadiaPlusBootstrap extends StatefulWidget {
  const ArcadiaPlusBootstrap({super.key});

  @override
  State<ArcadiaPlusBootstrap> createState() => _ArcadiaPlusBootstrapState();
}

class _ArcadiaPlusBootstrapState extends State<ArcadiaPlusBootstrap> {
  bool _accepted = false;
  bool _exiting = false;
  bool _ready = false;
  late final _fonts = FontSettingsProvider();
  late final _navigation = NavigationPreferences();
  WallpaperProvider? _wallpaper;

  @override
  void dispose() {
    _uiMounted = false;
    AppRenderPolicy.stop();
    AppMemoryPolicy.stop();
    if (_accepted) {
      CacheMaintenance.instance.stop();
      AppLifecycle.instance.stop();
      _fonts.dispose();
      _navigation.dispose();
      _wallpaper?.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    AppMemoryPolicy.start(readCore: NativeCoreService.instance.readCoreHeap);
    AppRenderPolicy.start();
    if (PlatformUtils.isDesktop) {
      unawaited(_guarded('desktop window', PlatformUtils.initDesktopWindow));
    }
  }

  void _accept({required bool restored}) {
    if (_accepted || _exiting) return;
    setState(() => _accepted = true);
    _usageAcknowledged = true;
    AppTypography.registerLicenses();
    AppLifecycle.instance.start();
    if (Platform.isAndroid) {
      unawaited(
        _guarded('Android consent', () async {
          await _androidCommands.invokeMethod<void>(
            'acknowledgeUsage',
            !restored,
          );
        }),
      );
    }
    unawaited(_initialize());
  }

  Future<void> _exit() async {
    if (_accepted || _exiting) return;
    _exiting = true;
    try {
      if (Platform.isIOS) exit(0);
      if (PlatformUtils.isDesktop) {
        await ServicesBinding.instance.exitApplication(AppExitType.required);
      } else {
        await SystemNavigator.pop();
      }
    } finally {
      _exiting = false;
    }
  }

  Future<void> _initialize() async {
    await Future.wait<void>([
      _restoreAppearance('fonts', _fonts.ready),
      _restoreAppearance('navigation', _navigation.ready),
      _guarded('native core', () async {
        await NativeCoreService.instance.initialize();
      }),
      _guarded('storage', () async {
        await _storageReady;
        if (!mounted) return;
        CacheMaintenance.instance.start();
        final settings = await StorageService.instance.getGeneralSettings();
        if (mounted) {
          AnimationUtils.setHapticEnabled(settings.hapticFeedbackEnabled);
        }
      }),
      _guarded(
        'device info',
        () => DeviceInfoUtils.initialize().timeout(const Duration(seconds: 3)),
      ),
      _guarded('platform detection', () async {
        await PlatformUtils.checkHarmonyOS().timeout(
          const Duration(seconds: 3),
          onTimeout: () => false,
        );
      }),
    ]);

    if (!mounted) return;
    // Resolve the stored background and navigation geometry before the first
    // page is laid out. Image decoding stays asynchronous in the backdrop.
    final wallpaper = _wallpaper = WallpaperProvider();
    await _restoreAppearance('wallpaper', wallpaper.ready);
    if (!mounted) return;
    if (PlatformUtils.isMobile) {
      await _guarded('orientation', () async {
        await SystemChrome.setPreferredOrientations(const [])
            .timeout(const Duration(seconds: 3));
      });
    }

    if (mounted) {
      AppMemoryPolicy.checkHeadroom();
      setState(() => _ready = true);
    }
  }

  // A slow font pack or wallpaper must not hold the service controls behind
  // the splash screen. Each provider publishes its own update when it finishes.
  Future<void> _restoreAppearance(String name, Future<void> ready) =>
      _guarded(name, () => ready.timeout(const Duration(seconds: 3)));

  Future<void> _guarded(
    String component,
    Future<void> Function() operation,
  ) async {
    try {
      await operation();
      debugPrint('$component initialized');
    } catch (error, stackTrace) {
      debugPrint('Failed to initialize $component: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_accepted) {
      return UsageNoticeGate(
        onAccepted: _accept,
        onExit: () => unawaited(_exit()),
      );
    }
    if (_ready) {
      return ArcadiaPlusApp(
        fonts: _fonts,
        navigation: _navigation,
        wallpaper: _wallpaper!,
      );
    }

    return const Directionality(
      textDirection: TextDirection.ltr,
      child: AppMotionScope(child: _StartupScreen()),
    );
  }
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen();

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    const logoSize = 132.0;
    return ColoredBox(
      color: dark ? Colors.black : Colors.white,
      child: Center(
        child: SpringMotion(
          initialValue: .84,
          target: 1,
          spring: AppMotion.fastSpatialSpring,
          builder: (scale, child) =>
              ScaleTransition(scale: scale, child: child),
          child: SizedBox.square(
            dimension: logoSize,
            child: Image.asset(
              dark ? 'assets/AcadiaPlusDark.jpg' : 'assets/AcadiaPlusLight.jpg',
              cacheWidth: (logoSize * MediaQuery.devicePixelRatioOf(context))
                  .ceil(),
              filterQuality: FilterQuality.low,
            ),
          ),
        ),
      ),
    );
  }
}

class ArcadiaPlusApp extends StatefulWidget {
  const ArcadiaPlusApp({
    super.key,
    required this.fonts,
    required this.navigation,
    required this.wallpaper,
  });

  final FontSettingsProvider fonts;
  final NavigationPreferences navigation;
  final WallpaperProvider wallpaper;

  @override
  State<ArcadiaPlusApp> createState() => _ArcadiaPlusAppState();
}

class _ArcadiaPlusAppState extends State<ArcadiaPlusApp> {
  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      unawaited(_androidState.restoreAndroidRootCapture());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showErrorDialogIfNeeded());
    });
  }

  Future<void> _showErrorDialogIfNeeded() async {
    final nativeCore = NativeCoreService.instance;
    while (mounted && !nativeCore.isReady) {
      final context = navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      await RustInitErrorDialog.show(
        context,
        errorDetails: nativeCore.lastError,
      );
      if (!mounted) return;
      if (await nativeCore.initialize()) {
        if (mounted) setState(() {});
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        if (Platform.isAndroid)
          ChangeNotifierProvider.value(value: _androidState)
        else
          ChangeNotifierProvider(create: (_) => AppStateProvider()),
        ChangeNotifierProvider.value(value: widget.wallpaper),
        ChangeNotifierProvider(create: (_) => LayoutPreferences()),
        ChangeNotifierProvider.value(value: widget.navigation),
        ChangeNotifierProxyProvider<WallpaperProvider, ThemeProvider>(
          create: (_) => ThemeProvider(),
          update: (_, wallpaper, theme) =>
              theme!..setWallpaperPath(wallpaper.imagePath),
        ),
        ChangeNotifierProvider.value(value: widget.fonts),
        ChangeNotifierProvider(
          lazy: false,
          create: (context) => ProfilesProvider(
            onPrepared: context.read<AppStateProvider>().applyProfileRefresh,
            validateConfig: context.read<AppStateProvider>().testConfiguration,
          ),
        ),
        ChangeNotifierProvider(
          create: (context) => NetworkSettingsProvider(
            enableDesktopProxy: context
                .read<AppStateProvider>()
                .enableDesktopSystemProxy,
          ),
        ),
        ChangeNotifierProvider(create: (_) => LocaleProvider()),
        ChangeNotifierProxyProvider<AppStateProvider, ProxiesProvider>(
          create: (context) => ProxiesProvider(
            prepareEngine: context
                .read<AppStateProvider>()
                .prepareLatencyEngine,
          ),
          update: (_, state, provider) =>
              provider!..setCoreVersion(state.version),
        ),
        ChangeNotifierProvider(create: (_) => DnsSettingsProvider()),
        ChangeNotifierProvider(create: (_) => GeneralSettingsProvider()),
        ChangeNotifierProvider(create: (_) => ExitIpController()),
        ChangeNotifierProvider(create: (_) => UpdateProvider()),
      ],
      child: Consumer3<ThemeProvider, LocaleProvider, FontSettingsProvider>(
        builder: (context, themeProvider, localeProvider, fontSettings, child) {
          final typography = fontSettings.typography(
            AppLocalizations.resolveLocale(
              localeProvider.currentLocale ??
                  WidgetsBinding.instance.platformDispatcher.locale,
              AppLocalizations.supportedLocales,
            ),
          );
          final lightTheme = themeProvider.getCurrentTheme(
            Brightness.light,
            typography: typography,
          );
          final darkTheme = themeProvider.getCurrentTheme(
            Brightness.dark,
            typography: typography,
          );
          return Selector<WallpaperProvider, BackgroundMode>(
            selector: (_, wallpaper) => wallpaper.settings.mode,
            builder: (context, background, child) =>
                Selector<AppStateProvider, ThemeMode>(
                  selector: (_, appState) => appState.themeMode,
                  builder: (context, themeMode, child) => MaterialApp.router(
                    title: 'ArcadiaPlus',
                    debugShowCheckedModeBanner: false,
                    theme: _backgroundTheme(lightTheme, background),
                    darkTheme: _backgroundTheme(darkTheme, background),
                    themeMode: themeMode,
                    themeAnimationDuration: AppMotion.duration(context),
                    themeAnimationCurve: AppMotion.curve,
                    locale: localeProvider.currentLocale,
                    localeResolutionCallback: AppLocalizations.resolveLocale,
                    localizationsDelegates: const [
                      AppLocalizations.delegate,
                      GlobalMaterialLocalizations.delegate,
                      GlobalWidgetsLocalizations.delegate,
                      GlobalCupertinoLocalizations.delegate,
                    ],
                    supportedLocales: AppLocalizations.supportedLocales,
                    routerConfig: _router,
                    builder: (context, child) => AppMotionScope(
                      child: WallpaperBackdrop(
                        child: child ?? const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
          );
        },
      ),
    );
  }
}

ThemeData _backgroundTheme(ThemeData base, BackgroundMode mode) =>
    switch (mode) {
      BackgroundMode.plain => base,
      BackgroundMode.expressive => AppTheme.withPetalBackdrop(base),
      BackgroundMode.image => AppTheme.withTranslucentSurfaces(base),
    };

final GoRouter _router = GoRouter(
  navigatorKey: navigatorKey,
  observers: [routeObserver],
  routes: [
    ShellRoute(
      builder: (context, state, child) {
        return UpdatePromptHost(child: AdaptiveScaffold(body: child));
      },
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const HomeScreen(),
            transition: AppPageTransition.destination,
          ),
        ),
        GoRoute(
          path: '/proxies',
          pageBuilder: (context, state) => buildAppPage(
            state,
            ProxiesScreen(initialGroup: state.uri.queryParameters['group']),
            transition: AppPageTransition.destination,
          ),
        ),
        GoRoute(
          path: '/profiles',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const ProfilesScreen(),
            transition: AppPageTransition.destination,
          ),
        ),
        GoRoute(
          path: '/connections',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const ConnectionsScreen(),
            transition: AppPageTransition.destination,
          ),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const SettingsScreen(),
            transition: AppPageTransition.destination,
          ),
        ),
        GoRoute(
          path: '/logs',
          pageBuilder: (context, state) =>
              buildAppPage(state, const LogsScreen()),
        ),
        GoRoute(
          path: '/network-settings',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const NetworkSettingsScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/about',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const AboutScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/sniffer-settings',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const SnifferSettingsScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/age-key',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const AgeKeyScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/dns-settings',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const DnsSettingsScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/basic-config',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const BasicConfigScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/advanced-config',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const AdvancedConfigScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/rules',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const RulesScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/navigation-appearance',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const NavigationAppearanceScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
        GoRoute(
          path: '/wallpaper',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const WallpaperScreen(),
            transition: AppPageTransition.hierarchical,
          ),
        ),
      ],
    ),
  ],
);
