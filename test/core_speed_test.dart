import 'dart:async';

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/rust/types.dart';
import 'package:arcadiaplus/src/services/core_speed_test.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/network_speed_card.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestProbe implements CoreSpeedTest {
  final result = Completer<SpeedTestReading>();
  bool cancelled = false;
  String? outbound;

  @override
  void cancel() => cancelled = true;

  @override
  Future<SpeedTestReading> measure(String? tag) {
    outbound = tag;
    return result.future;
  }
}

SpeedMeasurement _sample(
  String? tag, {
  String? ip,
  double latency = 2.54,
  double download = 123,
  double upload = 21,
  int downloadBytes = 8 << 20,
  int uploadBytes = 2 << 20,
}) => SpeedMeasurement(
  tag: tag,
  ip: ip ?? (tag == null ? '2001:db8::1234' : '192.0.2.15'),
  isp: 'Example ISP',
  city: 'Exit city',
  serverOperator: 'Cloudflare',
  serverCity: 'Test site',
  colo: 'TST',
  latencyMs: latency,
  downloadMbps: download,
  uploadMbps: upload,
  downloadBytes: BigInt.from(downloadBytes),
  uploadBytes: BigInt.from(uploadBytes),
);

void main() {
  final probes = <_TestProbe>[];
  late DashboardDiagnostics diagnostics;
  setUp(() {
    probes.clear();
    diagnostics = DashboardDiagnostics(
      coreFactory: () {
        final probe = _TestProbe();
        probes.add(probe);
        return probe;
      },
      proxyTags: () async => ['entry', 'chain'],
    )..configure(null, visible: true, coreAvailable: true, proxyRunning: true);
  });
  tearDown(() => diagnostics.dispose());

  test('rejects partial, non-finite and invalid native observations', () {
    for (final result in [
      _sample(null, ip: 'not-an-address'),
      _sample(null, ip: 'fe80::1%eth0'),
      _sample(null, latency: double.nan),
      _sample(null, latency: -1),
      _sample(null, latency: 45001),
      _sample(null, download: double.infinity),
      _sample(null, upload: 0),
      _sample(null, downloadBytes: (8 << 20) - 1),
      _sample(null, uploadBytes: (2 << 20) + 1),
    ]) {
      expect(
        () => CorduitSpeedTest.reading(result, null),
        throwsFormatException,
      );
    }
  });

  testWidgets('a stalled tag lookup releases the controls after 15 seconds', (
    tester,
  ) async {
    final tags = Completer<List<String>>();
    final controller = DashboardDiagnostics(proxyTags: () => tags.future)
      ..configure(null, visible: true, coreAvailable: true, proxyRunning: true);
    addTearDown(controller.dispose);
    final pending = controller.measureProxy((_) async => fail('late picker'));
    await tester.pump(const Duration(seconds: 15));
    await pending;
    expect(controller.canMeasureProxy, isTrue);
    tags.complete(['late', 'stale']);
    await tester.pump();
    expect(
      controller.reading(SpeedPath.proxy).phase,
      SpeedTestPhase.unavailable,
    );
  });

  testWidgets(
    'timeout cancels only the running probe and ignores a late reply',
    (tester) async {
      final pending = diagnostics.measureDirect();
      await tester.pump(const Duration(seconds: 65));
      await pending;
      expect(probes.single.cancelled, isTrue);
      expect(
        diagnostics.reading(SpeedPath.direct).phase,
        SpeedTestPhase.unavailable,
      );
      final next = diagnostics.measureDirect();
      probes.first.result.complete(
        CorduitSpeedTest.reading(_sample(null), null),
      );
      await tester.pump();
      expect(diagnostics.measuring, isTrue);
      expect(probes.last.cancelled, isFalse);
      probes.last.result.complete(
        CorduitSpeedTest.reading(_sample(null), null),
      );
      await next;
      expect(
        diagnostics.reading(SpeedPath.direct).phase,
        SpeedTestPhase.complete,
      );
    },
  );

  testWidgets(
    'cancel, refocus, reload and memory pressure invalidate a pending choice',
    (tester) async {
      for (final event in ['cancel', 'focus', 'reload', 'memory']) {
        final choice = Completer<String?>();
        final pending = diagnostics.measureProxy((_) => choice.future);
        await tester.pump();
        expect(diagnostics.canMeasureDirect, isFalse);
        await diagnostics.measureDirect();
        expect(probes, isEmpty);
        switch (event) {
          case 'cancel':
            diagnostics.cancel();
          case 'focus':
            AppLifecycle.instance.active.value = false;
            AppLifecycle.instance.active.value = true;
          case 'reload':
            ProxySelectionEvents.applied('profile-reloaded');
            await tester.pump();
          case 'memory':
            final cache = ImageCache();
            AppMemoryPolicy.sample(cache, null, pressure: true);
            AppMemoryPolicy.configure(cache);
        }
        choice.complete('chain');
        await tester.pump();
        expect(probes, isEmpty, reason: event);
        await pending;
        expect(diagnostics.canMeasureProxy, isTrue, reason: event);
      }
    },
  );

  testWidgets('a stale tag lookup cannot unlock a newer picker', (
    tester,
  ) async {
    final queries = <Completer<List<String>>>[];
    final controller = DashboardDiagnostics(
      proxyTags: () {
        final query = Completer<List<String>>();
        queries.add(query);
        return query.future;
      },
    );
    addTearDown(controller.dispose);
    void show(bool visible) => controller.configure(
      null,
      visible: visible,
      coreAvailable: true,
      proxyRunning: true,
    );
    show(true);
    final first = controller.measureProxy((_) async => fail('stale picker'));
    show(false);
    show(true);
    final second = controller.measureProxy((_) async => null);
    queries.first.complete(['first', 'second']);
    await first;
    expect(controller.canMeasureProxy, isFalse);
    queries.last.complete(['third', 'fourth']);
    await second;
    expect(controller.canMeasureProxy, isTrue);
  });

  testWidgets(
    'TUN without a listener measures both paths and keeps each exit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
              child: SingleChildScrollView(
                child: NetworkSpeedCard(diagnostics: diagnostics),
              ),
            ),
          ),
        ),
      );
      expect(probes, isEmpty);
      await tester.tap(find.text('Test direct'));
      await tester.pump();
      expect(probes.single.outbound, isNull);
      expect(find.text('Stop test'), findsOneWidget);
      await tester.tap(find.text('Test proxy'));
      expect(probes, hasLength(1));
      probes.single.result.complete(
        CorduitSpeedTest.reading(_sample(null), null),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test proxy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('chain'));
      await tester.pump(const Duration(milliseconds: 450));
      expect(probes.last.outbound, 'chain');
      probes.last.result.complete(
        CorduitSpeedTest.reading(_sample('chain'), 'chain'),
      );
      await tester.pumpAndSettle();
      expect(find.text('2001:db8::1234'), findsOneWidget);
      expect(find.text('192.0.2.15'), findsOneWidget);
      expect(find.textContaining('Example ISP · Exit city'), findsNWidgets(2));
      expect(
        find.textContaining('Cloudflare · Test site · TST'),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a successful transfer can report an unavailable exit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NetworkSpeedCard(diagnostics: diagnostics),
          ),
        ),
      ),
    );
    expect(find.text('IP lookup unavailable'), findsNothing);
    final run = diagnostics.measureDirect();
    probes.single.result.complete(
      const SpeedTestReading(SpeedTestPhase.complete, downloadMbps: 57.5),
    );
    await run;
    await tester.pumpAndSettle();
    expect(find.text('IP lookup unavailable'), findsOneWidget);
    expect(find.textContaining('57.5'), findsOneWidget);
    expect(find.textContaining('No test server completed'), findsNothing);
  });

  testWidgets(
    'late completions, changed routes and failures cannot overwrite a new run',
    (tester) async {
      final first = diagnostics.measureDirect();
      diagnostics.cancel();
      expect(probes.single.cancelled, isTrue);
      final second = diagnostics.measureDirect();
      probes.first.result.complete(
        CorduitSpeedTest.reading(_sample(null), null),
      );
      await first;
      expect(diagnostics.activePath, SpeedPath.direct);
      expect(diagnostics.reading(SpeedPath.direct).identity, isNull);
      probes.last.result.completeError(StateError('unavailable'));
      await second;
      expect(
        diagnostics.reading(SpeedPath.direct).phase,
        SpeedTestPhase.unavailable,
      );
      expect(diagnostics.canMeasureProxy, isTrue);
      final pending = diagnostics.measureProxy((tags) async => tags.first);
      await tester.pump();
      ProxySelectionEvents.applied('another');
      await tester.pump();
      expect(probes.last.cancelled, isTrue);
      probes.last.result.complete(
        CorduitSpeedTest.reading(_sample('entry'), 'entry'),
      );
      await pending;
      expect(diagnostics.reading(SpeedPath.proxy).phase, SpeedTestPhase.idle);
      expect(
        () => CorduitSpeedTest.reading(_sample(null), 'entry'),
        throwsFormatException,
      );
    },
  );

  testWidgets('memory pressure and loss of focus stop the active probe', (
    tester,
  ) async {
    final cache = ImageCache();
    addTearDown(() => AppMemoryPolicy.configure(cache));
    for (final pressure in [false, true]) {
      final run = diagnostics.measureDirect();
      if (pressure) {
        AppMemoryPolicy.sample(cache, null, pressure: true);
      } else {
        AppLifecycle.instance.active.value = false;
        AppLifecycle.instance.active.value = true;
      }
      expect(probes.last.cancelled, isTrue);
      probes.last.result.completeError(StateError('cancelled'));
      await run;
      expect(diagnostics.measuring, isFalse);
    }
  });
}
