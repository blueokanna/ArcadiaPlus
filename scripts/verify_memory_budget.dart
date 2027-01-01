import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui'
    show FrameTiming, ImageFilter, PictureRecorder, ImageByteFormat;

import 'package:arcadiaplus/main.dart' as app;
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/screens/usage_notice_screen.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/native_core_service.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/speed_test_endpoint.dart';
import 'package:arcadiaplus/src/services/wallpaper_image.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/expressive_shape.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'verify_glass.dart';

/// Release-mode workload with the dashboard, GeoIP and native bridge loaded.
/// Uses a temporary provider and loopback sockets. Exit status includes the
/// lifetime RSS high-water mark, so a spike between snapshots still fails.
Future<void> main(List<String> arguments) async {
  // AndroidRuntime starts Dart without command-line arguments. The separate
  // Profile build can select Impeller's Vulkan backend for the pixel test.
  final androidGlass =
      const bool.fromEnvironment('VERIFY_ANDROID_GLASS') && Platform.isAndroid;
  if (!kReleaseMode && !(kProfileMode && androidGlass)) {
    throw StateError('Memory measurements require a Release build');
  }
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final isolated = Platform.isWindows
      ? support.path.endsWith('ArcadiaPlusMemoryBenchmark')
      : Platform.isAndroid && support.path.contains('.memorybench/');
  if (!isolated) {
    throw StateError('Build the workload with isolated app storage');
  }
  final verifyPressure =
      const bool.fromEnvironment('VERIFY_MEMORY_PRESSURE') ||
      arguments.contains('--memory-pressure');
  late final int noticePeak;
  late final int firstDashboardPeak;
  late final Map<String, int> dashboardMemory;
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
    if (androidGlass || arguments.contains('--glass')) {
      final sample = await verifyGlass();
      // Android can truncate long Flutter log lines. Publish each surface as
      // complete JSON and emit the summary last so a reader can detect loss.
      if (Platform.isAndroid) {
        for (final surface in ['finishes', 'indicator']) {
          final values = sample.remove(surface);
          debugPrintSynchronously(
            'ARCADIA_GLASS_${surface.toUpperCase()} ${jsonEncode(values)}',
          );
        }
      }
      debugPrintSynchronously('ARCADIA_GLASS ${jsonEncode(sample)}');
      exit(0);
    }
    if (arguments.contains('--wallpaper-cache')) {
      final sample = await _measureWallpaperCache();
      debugPrint('ARCADIA_WALLPAPER ${jsonEncode(sample)}');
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
    if (const bool.fromEnvironment('VERIFY_PROFILE_LATENCY') ||
        arguments.contains('--profile-latency')) {
      final result = await _verifyProfileLatency();
      debugPrintSynchronously('ARCADIA_LATENCY ${jsonEncode(result)}');
      exit(0);
    }
    if (arguments.contains('--service-status')) {
      final result = await _measureServices();
      debugPrintSynchronously('ARCADIA_SERVICES ${jsonEncode(result)}');
      exit(
        result['withinBudget'] == true && result['bothPathsCompleted'] == true
            ? 0
            : 1,
      );
    }
    if (arguments.contains('--network-speed')) {
      final nodes = arguments
          .where((value) => value.startsWith('--server='))
          .map((value) => value.substring(9))
          .toSet();
      final candidates = SpeedTestEndpoint.public
          .where((server) => nodes.isEmpty || nodes.contains(server.id))
          .toList();
      if (candidates.isEmpty) throw ArgumentError('Unknown speed test server');
      final result = await _measureNetwork(candidates);
      debugPrintSynchronously('ARCADIA_SPEED ${jsonEncode(result)}');
      exit(
        result['withinBudget'] == true && result['bothPathsCompleted'] == true
            ? 0
            : 1,
      );
    }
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
      final timings = await _measureNavigation(
        wallpaperPath: wallpaperFixture?.path,
      );
      final peak = ProcessInfo.maxRss;
      timings['peakRssBytes'] = peak;
      timings['budgetBytes'] = AppMemoryPolicy.processBudgetBytes;
      debugPrint('ARCADIA_FRAMES ${jsonEncode(timings)}');
      await restoreWallpaper();
      exit(peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes ? 0 : 1);
    }
    firstDashboardPeak = ProcessInfo.maxRss;
    dashboardMemory = await _sampleMemory();
    await NativeCoreService.instance.prepareGeoIp();
    if (NativeCoreService.instance.geoIpDatabasePath == null) {
      throw StateError('GeoIP database unavailable');
    }
  } catch (error, stack) {
    debugPrint('ARCADIA_BENCHMARK failed: $error\n$stack');
    await restoreWallpaper();
    exit(1);
  }
  // Flutter can point systemTemp at Android's code_cache. The native rule
  // worker accepts staging directories in the app's data and cache roots.
  final scratch = Platform.isAndroid
      ? await getApplicationCacheDirectory()
      : Directory.systemTemp;
  final directory = await scratch.createTemp('arcadia-memory-');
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
    final beforeProvider = await _sampleMemory();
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
    final preparation = Stopwatch()..start();
    final report = await providers.prepare(
      'benchmark',
      profile,
      allowLocalFiles: true,
      allowNetwork: false,
    );
    preparation.stop();
    final providerPeak = ProcessInfo.maxRss;
    final afterProvider = await _sampleMemory();
    if (report.entryCount != count + 1) throw StateError('Incomplete provider');
    final config = ConfigConverter.convertClashYamlToJson(
      profile,
      ruleProviderPaths: report.paths,
      requireCompleteRules: true,
    );
    AppMemoryPolicy.prepareRuleBuild(report.entryCount);
    await core.initializeCorduit(configJson: config);
    initialized = true;
    final initializedPeak = ProcessInfo.maxRss;
    await core.startCorduit();
    final startedPeak = ProcessInfo.maxRss;
    if (verifyPressure) {
      WidgetsBinding.instance.handleMemoryPressure();
      if (!AppMemoryPolicy.underPressure.value ||
          PaintingBinding.instance.imageCache.maximumSizeBytes > (1 << 20) ||
          !await core.isProxyRunning()) {
        throw StateError(
          'Memory pressure did not trim caches with the proxy running',
        );
      }
    }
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
    final runningMemory = await _sampleMemory();
    final live = await core.getSystemInfo();
    await core.stopCorduit();
    initialized = false;
    measurement = {
      'engine': await core.getVersion(),
      'entries': report.entryCount,
      'requests': 16,
      'ruleHits': rules.rules.first.matchedCount.toInt(),
      if (verifyPressure) 'memoryPressureVerified': true,
      'dashboardMemory': dashboardMemory,
      'beforeProviderMemory': beforeProvider,
      'providerMemory': afterProvider,
      'providerMicros': preparation.elapsedMicroseconds,
      'runningMemory': runningMemory,
      'stoppedMemory': await _sampleMemory(),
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
  if (Platform.isAndroid) {
    // Flutter can truncate a print at 1,023 bytes on Android. Emit complete
    // JSON records from the same process, with the final summary last.
    final stages = <String, Object?>{
      for (final key in const [
        'dashboardMemory',
        'beforeProviderMemory',
        'providerMemory',
        'runningMemory',
        'stoppedMemory',
      ])
        key: measurement.remove(key),
    };
    debugPrintSynchronously('ARCADIA_MEMORY_STAGES ${jsonEncode(stages)}');
  }
  debugPrintSynchronously('ARCADIA_MEMORY ${jsonEncode(measurement)}');
  exit(peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes ? 0 : 1);
}

Future<Map<String, int>> _sampleMemory() async {
  int? pssBytes;
  final resident = <String, int>{};
  if (Platform.isAndroid) {
    try {
      final status = await File('/proc/self/status').readAsString();
      for (final match in RegExp(
        r'^(RssAnon|RssFile|RssShmem):\s+(\d+) kB$',
        multiLine: true,
      ).allMatches(status)) {
        resident['${match[1]}Bytes'] = int.parse(match[2]!) * 1024;
      }
    } on FileSystemException {
      // The kernel may omit the per-process resident memory breakdown.
    }
    try {
      final rollup = await File('/proc/self/smaps_rollup').readAsString();
      final pss = RegExp(
        r'^Pss:\s+(\d+) kB$',
        multiLine: true,
      ).firstMatch(rollup);
      if (pss != null) pssBytes = int.parse(pss[1]!) * 1024;
    } on FileSystemException {
      // Some Android kernels restrict access to the smaps counters.
    }
  }
  return {
    'rssBytes': ProcessInfo.currentRss,
    'pssBytes': ?pssBytes,
    ...resident,
  };
}

Future<Map<String, Object>> _verifyProfileLatency() async {
  final context = app.navigatorKey.currentContext!;
  final appState = context.read<AppStateProvider>();
  final profiles = context.read<ProfilesProvider>();
  final proxies = context.read<ProxiesProvider>();
  final storage = StorageService.instance;
  final previousId = await storage.getActiveProfileId();
  final previousUrl = (await storage.getGeneralSettings()).speedTestUrl;
  String? fixtureId;
  // A saved global URL takes precedence over the fixture's group URLs. Keep
  // the probe on loopback even when a previous workload used a custom URL.
  await storage.updateGeneralSettings(
    (settings) =>
        settings.copyWith(speedTestUrl: GeneralSettings.defaultSpeedTestUrl),
  );
  try {
    return await _probeLocalProfile(
      appState,
      profiles,
      proxies,
      (id) => fixtureId = id,
    );
  } finally {
    try {
      if (fixtureId case final id?) {
        await profiles.deleteProfile(id);
        if (previousId != null) await storage.setActiveProfileId(previousId);
        final prefs = await SharedPreferences.getInstance();
        for (final group in (await ProfileSelections.saved(id)).keys) {
          await prefs.remove(ProfileSelections.key(id, group));
        }
        await prefs.remove(ProfileSelections.groupKey(id));
      }
    } finally {
      await storage.updateGeneralSettings(
        (settings) => settings.copyWith(speedTestUrl: previousUrl),
      );
    }
  }
}

Future<Map<String, Object>> _probeLocalProfile(
  AppStateProvider appState,
  ProfilesProvider profiles,
  ProxiesProvider proxies,
  ValueChanged<String> recordFixture,
) async {
  final peer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  const authority = 'latency.fixture.invalid';
  const success = 'GET /check?ticket=a%2Fb&ticket=2 HTTP/1.1';
  const unavailable = 'GET /unavailable HTTP/1.1';
  const slow = 'GET /slow HTTP/1.1';
  final requests = <String>[];
  peer.listen((request) async {
    if (request.method != 'CONNECT' ||
        request.uri.toString() != '$authority:80') {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final tunnel = await request.response.detachSocket(writeHeaders: false);
    try {
      tunnel.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      await tunnel.flush();
      await for (final line
          in tunnel
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        requests.add(line);
        if (line == slow) {
          await Future<void>.delayed(const Duration(milliseconds: 750));
          break;
        }
        final status = line == success
            ? '204 No Content'
            : '503 Service Unavailable';
        tunnel.write('HTTP/1.1 $status\r\nConnection: close\r\n\r\n');
        await tunnel.flush();
        break;
      }
    } finally {
      tunnel.destroy();
    }
  });
  proxies.retainView();
  late final Map<String, Object> sample;
  try {
    final source =
        '''
dns:
  enable: false
  proxy-server-hosts: {edge.fixture.invalid: '127.0.0.1'}
proxies:
  - {name: edge, type: http, server: edge.fixture.invalid, port: ${peer.port}}
proxy-groups:
  - {name: Pool, type: select, proxies: [edge, Nested], url: 'http://$authority/check?ticket=a%2Fb&ticket=2', timeout: 2500}
  - {name: Nested, type: select, proxies: [edge]}
  - {name: Status, type: select, proxies: [edge], url: 'http://$authority/unavailable'}
  - {name: Deadline, type: select, proxies: [edge], url: 'http://$authority/slow', timeout: 250}
rules: ['MATCH,Pool']
''';
    if (!await profiles.addProfileFromFile(
      'Probe fixture',
      'fixture.yaml',
      source,
    )) {
      throw StateError('Could not import the latency fixture');
    }
    final id = profiles.profiles.last.id;
    recordFixture(id);
    if (!await profiles.selectProfile(id)) {
      throw StateError('Could not select the latency fixture');
    }
    await proxies.loadFromActiveProfile();
    if (proxies.canTestLatency) {
      throw StateError('Engine initialized before the probe');
    }
    proxies.selectGroup('Pool');
    await proxies.testLatency('edge');
    final single = proxies.getLatency('edge')?.latencyMs;
    await proxies.testAllLatencies();
    final batch = [
      for (final name in ['edge', 'Nested'])
        proxies.getLatency(name)?.latencyMs,
    ];
    if (single == null ||
        batch.contains(null) ||
        requests.where((line) => line == success).length != 3) {
      throw StateError(
        'Loopback probe failed: ${proxies.error ?? proxies.getLatency('edge')?.error}',
      );
    }
    proxies.selectGroup('Status');
    await proxies.testLatency('edge');
    final status = proxies.getLatency('edge')?.error;
    proxies.selectGroup('Deadline');
    final timer = Stopwatch()..start();
    await proxies.testLatency('edge');
    final elapsed = timer.elapsedMilliseconds;
    final deadline = proxies.getLatency('edge')?.error;
    if (status != 'HTTP 503' ||
        deadline != 'timeout' ||
        elapsed >= 750 ||
        !requests.contains(unavailable) ||
        !requests.contains(slow)) {
      throw StateError(
        'Unexpected latency failures: $status, $deadline ($elapsed ms)',
      );
    }
    final rules = await core.getRulesWindow(offset: 0, limit: 2, refresh: true);
    if (await core.isProxyRunning() ||
        rules.rules.single.outbound != 'REJECT') {
      throw StateError('Probe unexpectedly initialized the forwarding profile');
    }
    sample = {
      'singleMs': single,
      'batchMs': batch,
      'httpFailure': status!,
      'deadlineFailure': deadline!,
      'deadlineElapsedMs': elapsed,
      'peakRssBytes': ProcessInfo.maxRss,
      'memory': await _sampleMemory(),
    };
  } finally {
    try {
      await _closeInspectionView(appState, proxies.releaseView);
    } finally {
      await peer.close(force: true);
    }
  }

  appState.retainRuleView();
  try {
    appState.retainRuleView();
    try {
      await appState.prepareRuleSource();
    } finally {
      appState.releaseRuleView();
    }
    final rules = await core.getRulesWindow(offset: 0, limit: 2, refresh: true);
    if (!rules.rules.any((rule) => rule.outbound == 'Pool')) {
      throw StateError('The remaining rule view lost the forwarding rules');
    }
  } finally {
    await _closeInspectionView(appState, appState.releaseRuleView);
  }
  return {...sample, 'latencyEngineReleased': true, 'ruleEngineReleased': true};
}

Future<void> _closeInspectionView(
  AppStateProvider appState,
  VoidCallback release,
) async {
  // AppState notifies after the native stop has completed.
  final stopped = Completer<void>();
  void observeStop() {
    if (!ConfiguredProxyEngine.instance.hasLocalEngine &&
        !stopped.isCompleted) {
      stopped.complete();
    }
  }

  appState.addListener(observeStop);
  try {
    release();
    observeStop();
    await stopped.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw StateError('The offline engine did not release'),
    );
  } finally {
    appState.removeListener(observeStop);
  }
  await ConfiguredProxyEngine.instance.transaction((_) async {});
  try {
    await core.getRulesWindow(offset: 0, limit: 1, refresh: true);
  } catch (error) {
    if (error == 'Proxy not initialized') return;
    rethrow;
  }
  throw StateError('Corduit retained its offline rule table');
}

Future<Map<String, Object?>> _measureNetwork(
  List<SpeedTestEndpoint> candidates,
) => _measureProbePaths((port) async {
  final timer = Stopwatch()..start();
  final diagnostics = _configureDiagnostics(port);
  try {
    await diagnostics.measureSpeed(candidates);
    final reading = diagnostics.reading(SpeedPath.current);
    return {
      'completed': reading.phase == SpeedTestPhase.complete,
      'phase': reading.phase.name,
      'server': reading.server?.id,
      'httpLatencyUs': reading.latency?.inMicroseconds,
      'downloadMbps': reading.downloadMbps,
      'uploadMbps': reading.uploadMbps,
      'exitAddressReturned': reading.identity != null,
      'exitOrganizationReturned': reading.identity?.report.organization != null,
      'exitLocationReturned': reading.identity?.report.location != null,
      'exitSeenByTestServer': reading.identity?.sameServer,
      'elapsedMs': timer.elapsedMilliseconds,
      'peakRssBytes': ProcessInfo.maxRss,
    };
  } finally {
    diagnostics.dispose();
  }
});

Future<Map<String, Object?>> _measureServices() =>
    _measureProbePaths((port) async {
      final timer = Stopwatch()..start();
      final diagnostics = _configureDiagnostics(port);
      try {
        await diagnostics.checkServices();
        final samples = [
          for (final service in DashboardService.values)
            if (diagnostics.observation(service) case final sample?)
              {
                'service': service.name,
                'httpStatus': sample.status,
                'elapsedUs': sample.elapsed.inMicroseconds,
                'timedOut': sample.timedOut,
              },
        ];
        return {
          'completed': samples.length == DashboardService.values.length,
          'observations': samples,
          'responses': samples
              .where((sample) => sample['httpStatus'] != null)
              .length,
          'elapsedMs': timer.elapsedMilliseconds,
          'peakRssBytes': ProcessInfo.maxRss,
        };
      } finally {
        diagnostics.dispose();
      }
    });

DashboardDiagnostics _configureDiagnostics(int? port) =>
    DashboardDiagnostics()..configure((
      proxy: port != null,
      listener: port == null
          ? null
          : (host: '127.0.0.1', port: port, user: null, password: null),
      mode: ProxyMode.rule,
    ), visible: true);

Future<Map<String, Object?>> _measureProbePaths(
  Future<Map<String, Object?>> Function(int? port) measure,
) async {
  final before = ProcessInfo.maxRss;
  final direct = await measure(null);
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  await core.initializeCorduit(
    configJson: ConfigConverter.convertClashYamlToJson(
      jsonEncode({
        'bind-address': '127.0.0.1',
        'mixed-port': port,
        'dns': {'enable': false},
        'rules': ['MATCH,DIRECT'],
      }),
    ),
  );
  Map<String, Object?> proxy;
  try {
    await core.startCorduit();
    proxy = await measure(port);
    final rules = await core.getRulesWindow(offset: 0, limit: 1, refresh: true);
    proxy['listenerRuleHits'] = rules.rules.first.matchedCount.toInt();
  } finally {
    await core.stopCorduit();
  }
  final peak = ProcessInfo.maxRss;
  return {
    'startingPeakRssBytes': before,
    'peakRssBytes': peak,
    'budgetBytes': AppMemoryPolicy.processBudgetBytes,
    'withinBudget': peak > 0 && peak <= AppMemoryPolicy.processBudgetBytes,
    'bothPathsCompleted':
        direct['completed'] == true &&
        proxy['completed'] == true &&
        (proxy['listenerRuleHits'] as int) > 0,
    'direct': direct,
    'localProxy': proxy,
  };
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

Future<Map<String, Object>> _measureNavigation({String? wallpaperPath}) async {
  final wallpaper = wallpaperPath != null;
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
  // Check the rendered layer outside the timed section. A stale preference
  // or a resource fallback must not produce a mislabeled workload.
  Animation<double>? petals;
  var hasPicture = false;
  void inspect(Element element) {
    final widget = element.widget;
    if (widget is ExpressiveShape &&
        widget.key == const ValueKey('wallpaper-petals')) {
      petals = widget.progress;
    }
    if (widget case Image(image: WallpaperImage(:final path))
        when path == wallpaperPath) {
      hasPicture = true;
    }
    element.visitChildren(inspect);
  }

  binding.rootElement!.visitChildren(inspect);
  final initialPetalPhase = petals?.value;
  if (wallpaper ? !hasPicture : initialPetalPhase == null) {
    throw StateError('The expected background did not render');
  }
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
    if (!wallpaper && petals!.value == initialPetalPhase) {
      throw StateError('Petal animation did not advance during navigation');
    }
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
    'background': wallpaper ? 'image' : 'animatedPetals',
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

/// Count the actual decoded frames for one window and its framing preview.
/// Run in an isolated process without other images in the Flutter cache.
Future<Map<String, Object>> _measureWallpaperCache() async {
  runApp(const SizedBox.shrink());
  await WidgetsBinding.instance.endOfFrame;
  final directory = await Directory.systemTemp.createTemp('arcadia-frames-');
  final cache = PaintingBinding.instance.imageCache;
  AppMemoryPolicy.configure(cache);
  try {
    final file = await _writeWallpaperFixture(
      directory,
      width: 1536,
      height: 1536,
    );
    final samples = <Map<String, Object>>[];
    for (final (blur, constrained) in [
      (0.0, false),
      (18.0, false),
      (18.0, true),
    ]) {
      AppMemoryPolicy.sample(cache, constrained ? 370000000 : 100000000);
      final provider = WallpaperBackdrop.imageProvider(
        file.path,
        blur: blur,
        constrained: AppMemoryPolicy.constrained.value,
      );
      final window = provider.resolve(ImageConfiguration.empty);
      final preview = provider.resolve(ImageConfiguration.empty);
      final ready = Completer<int>();
      final listener = ImageStreamListener((info, _) {
        if (!ready.isCompleted) ready.complete(info.sizeBytes);
        info.dispose();
      }, onError: ready.completeError);
      window.addListener(listener);
      preview.addListener(listener);
      final bytes = await ready.future.timeout(const Duration(seconds: 10));
      if (window.completer != preview.completer ||
          bytes != 4 * provider.extent * provider.extent) {
        throw StateError('Unexpected wallpaper sharing or decode size');
      }
      window.removeListener(listener);
      if (!cache.statusForKey(provider).live) {
        throw StateError('The preview lost its live frame');
      }
      final retained = cache.currentSizeBytes;
      preview.removeListener(listener);
      if (!cache.statusForKey(provider).untracked ||
          cache.currentSizeBytes != 0) {
        throw StateError('A stale wallpaper frame remains in the cache');
      }
      samples.add({
        'blur': blur,
        'constrained': constrained,
        'extent': provider.extent,
        'frameBytes': bytes,
        'sharedByPreview': true,
        'cachedWithPreviewBytes': retained,
        'cachedAfterReleaseBytes': cache.currentSizeBytes,
      });
      await WidgetsBinding.instance.endOfFrame;
    }
    return {
      'sourcePx': [1536, 1536],
      'samples': samples,
    };
  } finally {
    await directory.delete(recursive: true);
  }
}

Future<File> _writeWallpaperFixture(
  Directory directory, {
  int width = 1080,
  int height = 720,
}) async {
  await directory.create(recursive: true);
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xff06242f), BlendMode.src);
  final paint = Paint()..color = const Color(0xfffefefe);
  for (var y = 0; y < height; y += 120) {
    for (var x = y % 240; x < width; x += 240) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), y.toDouble(), 120, 120),
        paint,
      );
    }
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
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
