import 'dart:async';
import 'dart:io' show Platform;

import 'package:arcadia_expressive/material.dart';

import 'src/services/exit_ip_service.dart';
import 'src/services/cache_maintenance.dart';
import 'src/theme/app_motion.dart';
import 'src/widgets/spring_motion.dart';

import 'package:arcadiaplus/src/widgets/app_motion_scope.dart';
import 'package:arcadiaplus/src/theme/app_typography.dart';
import 'package:flutter/services.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/theme_provider.dart';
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
import 'package:arcadiaplus/src/screens/basic_config_screen.dart';
import 'package:arcadiaplus/src/screens/advanced_config_screen.dart';
import 'package:arcadiaplus/src/screens/rules_screen.dart';
import 'package:arcadiaplus/src/screens/proxies_screen.dart';
import 'package:arcadiaplus/src/screens/about_screen.dart';
import 'package:arcadiaplus/src/screens/wallpaper_screen.dart';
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
import 'package:go_router/go_router.dart';
import 'package:dynamic_color/dynamic_color.dart';

bool _errorDialogShown = false;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (PlatformUtils.isOHOS) OhosPreferences.register();
  if (Platform.isAndroid) _registerAndroidCommands();
  _showUi();
}

// A cold tile click or JobScheduler invocation starts the same profile pipeline
// as the Activity. No render tree is mounted until an Activity attaches.
@pragma('vm:entry-point')
void androidServiceMain() {
  WidgetsFlutterBinding.ensureInitialized();
  _registerAndroidCommands();
}

final _storageReady = StorageService.instance.init();
final _androidState = AppStateProvider();
bool _uiMounted = false;

void _registerAndroidCommands() {
  const channel = MethodChannel('com.arcadiaplus/runtime');
  channel.setMethodCallHandler((call) async {
    if (call.method == 'showUi') {
      if (_uiMounted) unawaited(_androidState.restoreAndroidRootCapture());
      _showUi();
      return true;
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
    channel.invokeMethod<bool>('ready').then((show) {
      if (show == true) _showUi();
    }),
  );
}

void _showUi() {
  if (_uiMounted) return;
  _uiMounted = true;
  AppTypography.registerLicenses();
  AppMemoryPolicy.configure(PaintingBinding.instance.imageCache);
  AppMemoryPolicy.start();
  AppLifecycle.instance.start();
  runApp(const ArcadiaPlusBootstrap());
}

class ArcadiaPlusBootstrap extends StatefulWidget {
  const ArcadiaPlusBootstrap({super.key});

  @override
  State<ArcadiaPlusBootstrap> createState() => _ArcadiaPlusBootstrapState();
}

class _ArcadiaPlusBootstrapState extends State<ArcadiaPlusBootstrap> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    await Future.wait<void>([
      _guarded('native core', () async {
        await NativeCoreService.instance.initialize();
      }),
      _guarded('storage', () async {
        await _storageReady;
        CacheMaintenance.instance.start();
        final settings = await StorageService.instance.getGeneralSettings();
        AnimationUtils.setHapticEnabled(settings.hapticFeedbackEnabled);
      }),
      _guarded('device info', DeviceInfoUtils.initialize),
      _guarded('platform detection', () async {
        await PlatformUtils.checkHarmonyOS().timeout(
          const Duration(seconds: 3),
          onTimeout: () => false,
        );
      }),
    ]);

    await Future.wait<void>([
      if (PlatformUtils.isDesktop)
        _guarded('desktop window', PlatformUtils.initDesktopWindow),
      if (PlatformUtils.isMobile)
        _guarded('orientation', () async {
          // Let Android respect auto-rotate, tablet posture and multi-window.
          await SystemChrome.setPreferredOrientations(const []);
        }),
    ]);

    if (mounted) {
      setState(() => _ready = true);
    }
  }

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
    if (_ready) {
      return const ArcadiaPlusApp();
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
  const ArcadiaPlusApp({super.key});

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
      _showErrorDialogIfNeeded();
    });
  }

  Future<void> _showErrorDialogIfNeeded() async {
    final nativeCore = NativeCoreService.instance;
    if (!nativeCore.isReady && !_errorDialogShown) {
      _errorDialogShown = true;
      final context = navigatorKey.currentContext;
      if (context != null) {
        await RustInitErrorDialog.show(
          context,
          errorDetails: nativeCore.lastError,
        );
        final success = await nativeCore.initialize();
        if (success) {
          if (mounted) {
            setState(() {});
          }
        } else {
          _errorDialogShown = false;
          await _showErrorDialogIfNeeded();
        }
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
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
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
            prepareEngine: context.read<AppStateProvider>().prepareEngine,
          ),
          update: (_, state, provider) =>
              provider!..setCoreVersion(state.version),
        ),
        ChangeNotifierProvider(create: (_) => DnsSettingsProvider()),
        ChangeNotifierProvider(create: (_) => GeneralSettingsProvider()),
        ChangeNotifierProvider(create: (_) => ExitIpController()),
        ChangeNotifierProvider(create: (_) => UpdateProvider()),
        ChangeNotifierProvider(create: (_) => WallpaperProvider()),
      ],
      child: DynamicColorBuilder(
        builder: (lightColorScheme, darkColorScheme) {
          return Consumer2<ThemeProvider, LocaleProvider>(
            builder: (context, themeProvider, localeProvider, child) {
              final dynamicAvailable =
                  lightColorScheme != null || darkColorScheme != null;
              if (themeProvider.dynamicColorAvailable != dynamicAvailable) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  themeProvider.setDynamicColorAvailable(dynamicAvailable);
                });
              }

              final lightDynamic = AppTheme.harmonizedDynamic(lightColorScheme);
              final darkDynamic = AppTheme.harmonizedDynamic(darkColorScheme);

              final lightTheme =
                  themeProvider.useDynamicColors && lightDynamic != null
                  ? AppTheme.createDynamicTheme(lightDynamic, Brightness.light)
                  : AppTheme.createTheme(
                      themeProvider.selectedTheme,
                      Brightness.light,
                    );

              final darkTheme =
                  themeProvider.useDynamicColors && darkDynamic != null
                  ? AppTheme.createDynamicTheme(darkDynamic, Brightness.dark)
                  : AppTheme.createTheme(
                      themeProvider.selectedTheme,
                      Brightness.dark,
                    );
              return Selector<WallpaperProvider, bool>(
                selector: (_, wallpaper) => wallpaper.isVisible,
                builder: (context, wallpaperVisible, child) =>
                    Selector<AppStateProvider, ThemeMode>(
                      selector: (_, appState) => appState.themeMode,
                      builder: (context, themeMode, child) =>
                          MaterialApp.router(
                            title: 'ArcadiaPlus',
                            debugShowCheckedModeBanner: false,
                            theme: wallpaperVisible
                                ? AppTheme.withTranslucentSurfaces(lightTheme)
                                : lightTheme,
                            darkTheme: wallpaperVisible
                                ? AppTheme.withTranslucentSurfaces(darkTheme)
                                : darkTheme,
                            themeMode: themeMode,
                            themeAnimationDuration: AppMotion.duration(context),
                            themeAnimationCurve: AppMotion.curve,
                            locale: localeProvider.currentLocale,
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
          );
        },
      ),
    );
  }
}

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
          path: '/logs',
          pageBuilder: (context, state) => buildAppPage(
            state,
            const LogsScreen(),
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
