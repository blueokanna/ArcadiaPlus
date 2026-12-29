import 'dart:convert';
import 'dart:io';
import 'dart:ui'
    show FrameTiming, ImageFilter, PictureRecorder, ImageByteFormat;

import 'package:arcadiaplus/main.dart' as app;
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/screens/usage_notice_screen.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'verify_glass.dart';

/// Release-mode workload with the dashboard, GeoIP and native bridge loaded.
/// Uses a temporary provider and loopback sockets. Exit status includes the
/// lifetime RSS high-water mark, so a spike between snapshots still fails.
Future<void> main(List<String> arguments) async {
  if (!kReleaseMode) throw StateError('Build this target in release mode');
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final isolated = Platform.isWindows
      ? support.path.endsWith('ArcadiaPlusMemoryBenchmark')
      : Platform.isAndroid && support.path.contains('.memorybench/');
  if (!isolated) {
    throw StateError('Build the workload with isolated app storage');
  }
  late final int noticePeak;
  late final int firstDashboardPeak;
  final wallpaperFrames = arguments.contains('--wallpaper-frames');
  final prefs = await SharedPreferences.getInstance();
  final savedWallpaper = wallpaperFrames
      ? prefs.getString('wallpaperSettings')
      : null;
  File? wallpaperFixture;
  Future<void> restoreWallpaper() async {
    final fixture = wallpaperFixture;
    if (fixture == null) return;
    if (savedWallpaper == null) {
      await prefs.remove('wallpaperSettings');
    } else {
      await prefs.setString('wallpaperSettings', savedWallpaper);
    }
    await fixture.delete();
  }

  try {
    if (Platform.isWindows &&
        (arguments.contains('--write-global') ||
            arguments.contains('--verify-global'))) {
      await _verifyRoutingRestart(write: arguments.contains('--write-global'));
      exit(0);
    }
    if (arguments.contains('--glass')) {
      final sample = await verifyGlass();
      debugPrint('ARCADIA_GLASS ${jsonEncode(sample)}');
      exit(0);
    }

    // Exercise the same first-run path even when benchmark storage is reused.
    if (prefs.containsKey(UsageNoticeGate.preferenceKey) &&
        !await prefs.remove(UsageNoticeGate.preferenceKey)) {
      throw StateError('Could not reset the isolated startup workload');
    }
    if (wallpaperFrames) {
      final fixture = wallpaperFixture = await _writeWallpaperFixture(support);
      final settings = WallpaperSettings(imagePath: fixture.path);
      if (!await prefs.setString(
        'wallpaperSettings',
        jsonEncode(settings.toJson()),
      )) {
        throw StateError('Could not enable the wallpaper fixture');
      }
    }
    app.main();
    await WidgetsBinding.instance.endOfFrame;
    UsageNoticeScreen? notice;
    void findNotice(Element element) {
      if (element.widget case final UsageNoticeScreen screen) {
        notice = screen;
      } else if (notice == null) {
        element.visitChildren(findNotice);
      }
    }

    final noticeTimeout = Stopwatch()..start();
    while (notice == null) {
      final root = WidgetsBinding.instance.rootElement;
      if (root != null) findNotice(root);
      if (notice != null) break;
      if (noticeTimeout.elapsed > const Duration(seconds: 15)) {
        throw StateError('Startup notice did not render');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    noticePeak = ProcessInfo.maxRss;
    notice!.onAccept();
    if (!await NativeCoreService.instance.initialize()) {
      throw StateError('Native core initialization failed');
    }
    final startup = Stopwatch()..start();
    while (app.navigatorKey.currentState == null) {
      if (startup.elapsed > const Duration(seconds: 15)) {
        throw StateError('Dashboard startup timed out');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await WidgetsBinding.instance.endOfFrame;
    final graphics = <String, Object?>{
      'shaderFilters': ImageFilter.isShaderFilterSupported,
    };
    if (Platform.isAndroid) {
      final device = await const MethodChannel('com.arcadiaplus/proxy')
          .invokeMapMethod<String, Object?>('getDeviceInfo');
      graphics['windowAccelerated'] = device?['windowAccelerated'];
    }
    debugPrint('ARCADIA_RENDERER ${jsonEncode(graphics)}');
    if (await core.isProxyRunning()) throw StateError('Engine already active');
    if (arguments.contains('--frames') || wallpaperFrames) {
      if (wallpaperFixture case final file?) {
        Object? failure;
        await precacheImage(
          WallpaperBackdrop.imageProvider(file.path, blur: 18),
          app.navigatorKey.currentContext!,
          onError: (error, _) => failure = error,
        );
        if (failure != null) {
          throw StateError('Could not decode wallpaper: $failure');
        }
      }
      final timings = await _measureNavigation(wallpaper: wallpaperFrames);
      final peak = ProcessInfo.maxRss;
      timings['peakRssBytes'] = peak;
      timings['budgetBytes'] = AppMemoryPolicy.processBudgetBytes;
      debugPrint('ARCADIA_FRAMES ${jsonEncode(timings)}');
      await restoreWallpaper();
      exit(peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes ? 0 : 1);
    }
    firstDashboardPeak = ProcessInfo.maxRss;
    await NativeCoreService.instance.prepareGeoIp();
    if (NativeCoreService.instance.geoIpDatabasePath == null) {
      throw StateError('GeoIP database unavailable');
    }
  } catch (error, stack) {
    debugPrint('ARCADIA_BENCHMARK failed: $error\n$stack');
    await restoreWallpaper();
    exit(1);
  }
  final directory = await Directory.systemTemp.createTemp('arcadia-memory-');
  final providers = RuleProviderService(storageRoot: () async => directory);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => request.response.close());
  var initialized = false;
  Map<String, Object>? measurement;
  try {
    final reservation = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final port = reservation.port;
    await reservation.close();
    final startupPeak = ProcessInfo.maxRss;
    final input = File('${directory.path}/domains.yaml');
    final file = input.openSync(mode: FileMode.write);
    const count = int.fromEnvironment('DOMAIN_COUNT', defaultValue: 150000);
    try {
      file.writeStringSync('payload:\n');
      for (var i = 0; i < count; i += 1000) {
        final block = StringBuffer();
        for (var j = i; j < i + 1000 && j < count; j++) {
          block.writeln("  - 'node-$j.budget.test'");
        }
        file.writeStringSync(block.toString());
      }
      file.writeStringSync("  - '+.localhost'\n");
    } finally {
      file.closeSync();
    }
    final profile = jsonEncode({
      'mixed-port': port,
      'dns': {'enable': false},
      'rule-providers': {
        'local': {'type': 'file', 'behavior': 'domain', 'path': input.path},
      },
      'rules': ['RULE-SET,local,DIRECT', 'MATCH,REJECT'],
    });
    final report = await providers.prepare('benchmark', profile);
    final providerPeak = ProcessInfo.maxRss;
    if (report.entryCount != count + 1) throw StateError('Incomplete provider');
    final config = ConfigConverter.convertClashYamlToJson(
      profile,
      ruleProviderPaths: report.paths,
      requireCompleteRules: true,
    );
    await core.initializeCorduit(configJson: config);
    initialized = true;
    final initializedPeak = ProcessInfo.maxRss;
    await core.startCorduit();
    final startedPeak = ProcessInfo.maxRss;
    client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
    final url = Uri.parse('http://localhost:${server.port}/');
    await Future.wait(
      List.generate(16, (_) async {
        final response = await (await client.getUrl(url)).close();
        await response.drain<void>();
        if (response.statusCode != HttpStatus.ok) {
          throw StateError('Proxy returned ${response.statusCode}');
        }
      }),
    ).timeout(const Duration(seconds: 30));
    final rules = await core.getRulesWindow(offset: 0, limit: 2, refresh: true);
    if (rules.rules.first.matchedCount != BigInt.from(16)) {
      throw StateError(
        'Unexpected provider hits: ${rules.rules.first.matchedCount}',
      );
    }
    final live = await core.getSystemInfo();
    await core.stopCorduit();
    initialized = false;
    measurement = {
      'engine': await core.getVersion(),
      'entries': report.entryCount,
      'requests': 16,
      'ruleHits': rules.rules.first.matchedCount.toInt(),
      'noticePeakBytes': noticePeak,
      'firstDashboardPeakBytes': firstDashboardPeak,
      'dashboardPeakBytes': startupPeak,
      'providerPeakBytes': providerPeak,
      'initializedPeakBytes': initializedPeak,
      'startedPeakBytes': startedPeak,
      'coreHeapBytes': live.coreHeapBytes.toInt(),
    };
  } catch (error, stack) {
    debugPrint(
      'ARCADIA_MEMORY failed at peak ${ProcessInfo.maxRss} bytes: $error\n$stack',
    );
  } finally {
    if (initialized) await core.stopCorduit();
    client.close(force: true);
    await server.close(force: true);
    providers.dispose();
    await directory.delete(recursive: true);
  }
  if (measurement == null) exit(1);
  final peak = ProcessInfo.maxRss;
  measurement['peakRssBytes'] = peak;
  measurement['budgetBytes'] = AppMemoryPolicy.processBudgetBytes;
  measurement['withinBudget'] =
      peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes;
  debugPrint('ARCADIA_MEMORY ${jsonEncode(measurement)}');
  exit(peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes ? 0 : 1);
}

/// Run the two phases in separate processes with the real Windows preference
/// plugin. The rule fallback rejects the probe, as does the default group member.
Future<void> _verifyRoutingRestart({required bool write}) async {
  const id = 'restart-check';
  final storage = StorageService.instance;
  await storage.init();
  final prefs = await SharedPreferences.getInstance();
  final loopback = InternetAddress.loopbackIPv4;
  final selectionKey = ProfileSelections.key(id, 'GLOBAL');
  if (write) {
    if (!await prefs.setBool('autoSystemProxy', false) ||
        !await prefs.setString(selectionKey, 'DIRECT')) {
      throw StateError('Failed to persist the test setup');
    }
    await storage.saveProfileConfig(id, '''
dns: {enable: false}
proxy-groups: [{name: GLOBAL, type: select, proxies: [REJECT, DIRECT]}]
rules: ["MATCH,REJECT"]
''');
    await storage.setActiveProfileId(id);
    await storage.updateGeneralSettings((_) => GeneralSettings(mode: 'rule'));
  }
  if (prefs.getBool('autoSystemProxy') != false ||
      await storage.getActiveProfileId() != id) {
    throw StateError('Run --write-global before --verify-global');
  }
  if (!await NativeCoreService.instance.initialize()) {
    throw StateError('Native initialization failed');
  }
  final state = AppStateProvider();
  try {
    if (write) {
      if (!await state.setProxyMode(ProxyMode.global)) {
        throw StateError('Mode not saved');
      }
      final reservations = <ServerSocket>[];
      final settings = GeneralSettingsProvider();
      try {
        for (var i = 0; i < 3; i++) {
          reservations.add(await ServerSocket.bind(loopback, 0));
        }
        await Future.wait([
          settings.setMixedPort(reservations[0].port),
          settings.setHttpPort(reservations[1].port),
          settings.setSocksPort(reservations[2].port),
          settings.setLogLevel('warn'),
        ]);
      } finally {
        settings.dispose();
        for (final socket in reservations) {
          await socket.close();
        }
      }
    }
    final saved = await storage.getGeneralSettings();
    if (saved.mode != 'global' ||
        saved.logLevel != 'warn' ||
        saved.allowLan ||
        saved.bindAddress != '127.0.0.1') {
      throw StateError('Incorrect persisted settings');
    }
    if (!write) {
      if (!await state.startService()) {
        throw StateError(state.serviceError ?? 'Startup failed');
      }
      if (state.proxyMode != ProxyMode.global ||
          await core.getProxyMode() != 1 ||
          state.probeListener?.port != saved.mixedPort) {
        throw StateError('Restored mode or port mismatch');
      }
      final server = await HttpServer.bind(loopback, 0);
      final client = HttpClient()
        ..findProxy = (_) => 'PROXY 127.0.0.1:${saved.mixedPort}';
      try {
        server.listen((request) {
          request.response.persistentConnection = false;
          request.response.write('restart-ok');
          request.response.close();
        });
        final request = await client.getUrl(
          Uri.http('127.0.0.1:${server.port}', '/'),
        );
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        if (response.statusCode != 200 ||
            await response.transform(utf8.decoder).join() != 'restart-ok') {
          throw StateError('Unexpected response through GLOBAL');
        }
      } finally {
        client.close(force: true);
        await server.close(force: true);
        await state.stopService();
      }
      await storage.setActiveProfileId(null);
      await storage.deleteProfile(id);
      await prefs.remove(selectionKey);
      await storage.updateGeneralSettings((_) => GeneralSettings());
    }
    debugPrint(
      'ARCADIA_ROUTING ${jsonEncode({'phase': write ? 'write' : 'verified', 'pid': pid, 'mode': saved.mode, 'port': saved.mixedPort})}',
    );
  } finally {
    if (state.isServiceRunning) await state.stopService();
    state.dispose();
  }
}

Future<Map<String, Object>> _measureNavigation({bool wallpaper = false}) async {
  final binding = WidgetsBinding.instance;
  final context = app.navigatorKey.currentContext!;
  final view = View.of(context);
  final router = GoRouter.of(context);
  if (MediaQuery.disableAnimationsOf(context)) {
    throw StateError('Navigation measurement requires active animations');
  }
  Future<void> navigate(String path, VoidCallback change) async {
    change();
    await binding.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (router.routerDelegate.currentConfiguration.last.matchedLocation !=
        path) {
      throw StateError('Navigation did not reach $path');
    }
  }

  final sections = [
    '/basic-config',
    '/dns-settings',
    '/about',
    '/wallpaper',
    '/sniffer-settings',
  ];
  await navigate('/settings', () => router.go('/settings'));
  if (!wallpaper) await navigate('/', () => router.go('/'));
  final frames = <FrameTiming>[];
  final collect = frames.addAll;
  final start = binding.platformDispatcher.frameData.frameNumber;
  binding.addTimingsCallback(collect);
  try {
    for (final section in sections) {
      if (wallpaper) {
        await navigate(section, () => router.push(section));
        await navigate('/settings', router.pop);
      } else {
        await navigate('/settings', () => router.go('/settings'));
        await navigate('/', () => router.go('/'));
      }
    }
    final last = binding.platformDispatcher.frameData.frameNumber;
    // Release batches frame timings. Keep the callback until the last frame
    // has reached the raster thread and its timing has arrived.
    final drain = Stopwatch()..start();
    while (frames.isEmpty || frames.last.frameNumber < last) {
      if (drain.elapsed > const Duration(seconds: 5)) {
        throw StateError('Incomplete Flutter frame timings');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    frames.removeWhere(
      (frame) => frame.frameNumber <= start || frame.frameNumber > last,
    );
  } finally {
    binding.removeTimingsCallback(collect);
  }
  if (frames.length < 10) throw StateError('Too few rendered frames');
  int p95(int Function(FrameTiming) durationUs) {
    final values = frames.map(durationUs).toList()..sort();
    return values[(values.length * .95).ceil() - 1];
  }

  final hz = view.display.refreshRate;
  final budgetUs = Duration.microsecondsPerSecond / hz;
  return {
    'transitions': 10,
    if (wallpaper) 'wallpaperPages': sections,
    'frames': frames.length,
    'refreshHz': hz,
    'widthPx': view.physicalSize.width,
    'heightPx': view.physicalSize.height,
    'buildP95Us': p95((f) => f.buildDuration.inMicroseconds),
    'rasterP95Us': p95((f) => f.rasterDuration.inMicroseconds),
    'overBudget': frames
        .where(
          (f) =>
              f.buildDuration.inMicroseconds > budgetUs ||
              f.rasterDuration.inMicroseconds > budgetUs,
        )
        .length,
  };
}

Future<File> _writeWallpaperFixture(Directory directory) async {
  await directory.create(recursive: true);
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xff06242f), BlendMode.src);
  final paint = Paint()..color = const Color(0xfffefefe);
  for (var y = 0; y < 720; y += 120) {
    for (var x = y % 240; x < 1080; x += 240) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), y.toDouble(), 120, 120),
        paint,
      );
    }
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(1080, 720);
    try {
      final bytes = (await image.toByteData(format: ImageByteFormat.png))!;
      return await File('${directory.path}/navigation-wallpaper.png')
          .writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          );
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
