import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show SemanticsAction;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/service_checks_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProbeAdapter implements HttpClientAdapter {
  _ProbeAdapter(this.reply);

  final FutureOr<ResponseBody> Function(Uri) reply;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return reply(options.uri);
  }

  @override
  void close({bool force = false}) => closed = true;
}

const _proxy = (
  proxy: true,
  mode: ProxyMode.rule,
  listener: (host: '127.0.0.1', port: 7891, user: null, password: null),
);
const _direct = (proxy: false, mode: ProxyMode.rule, listener: null);

Widget _checks(
  DashboardDiagnostics diagnostics, {
  double scale = 1,
  PageStorageBucket? bucket,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SingleChildScrollView(
        child: bucket == null
            ? ServiceChecksCard(diagnostics: diagnostics)
            : PageStorage(
                bucket: bucket,
                child: ServiceChecksCard(diagnostics: diagnostics),
              ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a reply only refreshes its tile until the group finishes', (
    tester,
  ) async {
    const service = DashboardService.disneyPlus;
    final replies = <String, Completer<ResponseBody>>{};
    final adapter = _ProbeAdapter((uri) {
      final reply = Completer<ResponseBody>();
      replies[uri.host] = reply;
      return reply.future;
    });
    final controller = DashboardDiagnostics(
      probeFactory: (_, _) => Dio()..httpClientAdapter = adapter,
    )..configure(_direct, visible: true);
    addTearDown(controller.dispose);
    var global = 0;
    var tile = 0;
    var unrelated = 0;
    controller.addListener(() => global++);
    controller.serviceUpdates(service).addListener(() => tile++);
    controller
        .serviceUpdates(DashboardService.google)
        .addListener(() => unrelated++);
    final pending = controller.checkServiceGroup(
      DashboardServiceGroup.essentials,
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(global, 1);
    expect(replies, contains(Uri.parse(service.url).host));
    replies[Uri.parse(service.url).host]!.complete(
      ResponseBody.fromString('', 204),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.isChecking(service), isFalse);
    expect((global, tile, unrelated), (1, 1, 0));
    controller.cancel();
    for (final reply in replies.values.where((reply) => !reply.isCompleted)) {
      reply.complete(ResponseBody.fromString('', 204));
    }
    await tester.pump(const Duration(milliseconds: 1));
    await pending;
    expect((global, tile, unrelated), (2, 1, 0));
  });

  testWidgets('all service marks report real header observations on demand', (
    tester,
  ) async {
    final first = Completer<ResponseBody>();
    var bodyCancelled = false;
    final body = StreamController<Uint8List>(
      onCancel: () {
        bodyCancelled = true;
      },
    );
    addTearDown(() => unawaited(body.close()));
    final adapter = _ProbeAdapter(
      (uri) => uri.host == 'www.disneyplus.com'
          ? first.future
          : ResponseBody.fromString('', 503),
    );
    final routes = <(bool, int)>[];
    final diagnostics = DashboardDiagnostics(
      probeFactory: (proxy, port) {
        routes.add((proxy, port));
        return Dio()..httpClientAdapter = adapter;
      },
    )..configure(_proxy, visible: true);
    addTearDown(diagnostics.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_checks(diagnostics, scale: 2));
    await tester.pump();
    expect(routes, isEmpty);
    final essentials = DashboardServiceGroup.essentials.services;
    for (final service in essentials) {
      expect(find.text(service.label), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == service.label,
        ),
        findsOneWidget,
      );
      final controls = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData())
          .where((node) => node.label == service.label);
      expect(controls, hasLength(1));
      final semanticsData = controls.single;
      expect(semanticsData.value, 'Not checked');
      expect(semanticsData.hasAction(SemanticsAction.tap), isTrue);
    }
    await tester.tap(find.byTooltip('Latency Test'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(routes, [(true, 7891)]);
    expect(adapter.requests.first.uri.host, 'www.disneyplus.com');
    first.complete(ResponseBody(body.stream, 204));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(
      adapter.requests.map((options) => options.uri.toString()),
      unorderedEquals(essentials.map((service) => service.url)),
    );
    expect(
      adapter.requests.every(
        (options) =>
            !options.followRedirects &&
            options.responseType == ResponseType.stream,
      ),
      isTrue,
    );
    expect(find.textContaining(' ms'), findsNWidgets(essentials.length));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'GitHub' &&
            widget.properties.value!.endsWith('ms · HTTP 503'),
      ),
      findsOneWidget,
    );
    expect(diagnostics.observation(DashboardService.github)?.status, 503);
    expect(bodyCancelled, isTrue);
    expect(adapter.closed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('catalogue groups persist and a full scan stays bounded', (
    tester,
  ) async {
    final bucket = PageStorageBucket();
    var open = 0;
    var peak = 0;
    final adapters = <_ProbeAdapter>[];
    final diagnostics = DashboardDiagnostics(
      probeFactory: (_, _) {
        final adapter = _ProbeAdapter((_) async {
          open++;
          if (open > peak) peak = open;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          open--;
          return ResponseBody.fromString('', 204);
        });
        adapters.add(adapter);
        return Dio()..httpClientAdapter = adapter;
      },
    )..configure(_direct, visible: true);
    addTearDown(diagnostics.dispose);
    await tester.pumpWidget(_checks(diagnostics, bucket: bucket));
    await tester.tap(find.text('Essentials'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Streaming & media'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey(DashboardService.netflix)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey(DashboardService.google)), findsNothing);
    expect(find.byType(Image), findsNWidgets(8));
    expect(adapters, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_checks(diagnostics, bucket: bucket));
    expect(
      find.byKey(const ValueKey(DashboardService.netflix)),
      findsOneWidget,
    );
    await tester.tap(find.text('Streaming & media'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test all services'));
    for (var frame = 0; frame < DashboardService.values.length; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(peak, 3);
    expect(
      adapters.single.requests.map((request) => request.uri.toString()),
      unorderedEquals(DashboardService.values.map((service) => service.url)),
    );
    expect(adapters.single.closed, isTrue);
    expect(find.byType(Image), findsNWidgets(8));
    expect(find.textContaining(' ms'), findsNWidgets(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a trim drains parallel probes then completes the queue serially',
    (tester) async {
      final cache = ImageCache();
      addTearDown(() => AppMemoryPolicy.configure(cache));
      final pending = Completer<void>();
      var active = 0;
      var peak = 0;
      final adapter = _ProbeAdapter((_) async {
        if (!pending.isCompleted) {
          await pending.future;
          return ResponseBody.fromString('', 204);
        }
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        active--;
        return ResponseBody.fromString('', 204);
      });
      final diagnostics = DashboardDiagnostics(
        probeFactory: (_, _) => Dio()..httpClientAdapter = adapter,
      )..configure(_direct, visible: true);
      addTearDown(diagnostics.dispose);
      await tester.pumpWidget(_checks(diagnostics));
      await tester.tap(find.byTooltip('Latency Test'));
      await tester.pump(const Duration(milliseconds: 1));
      expect(adapter.requests, hasLength(3));
      AppMemoryPolicy.sample(cache, null, pressure: true);
      await tester.pump();
      expect(diagnostics.serviceMemoryLimited, isTrue);
      expect(diagnostics.canMeasureCurrent, isFalse);
      expect(find.textContaining('one service at a time'), findsOneWidget);
      pending.complete();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 15));
      }
      await tester.pumpAndSettle();
      expect(peak, 1);
      expect(
        adapter.requests.map((r) => r.uri.toString()),
        unorderedEquals(
          DashboardServiceGroup.essentials.services.map((s) => s.url),
        ),
      );
      expect(adapter.closed, isTrue);
      expect(diagnostics.serviceMemoryLimited, isFalse);
      expect(diagnostics.ready, isTrue);
      expect(diagnostics.observation(DashboardService.disneyPlus)?.status, 204);
      expect(find.textContaining('one service at a time'), findsNothing);
    },
  );

  testWidgets('a service group can start while the OS is trimming memory', (
    tester,
  ) async {
    final cache = ImageCache();
    addTearDown(() => AppMemoryPolicy.configure(cache));
    AppMemoryPolicy.sample(cache, null, pressure: true);
    final replies = <Completer<ResponseBody>>[];
    final adapter = _ProbeAdapter((_) {
      final pending = Completer<ResponseBody>();
      replies.add(pending);
      return pending.future;
    });
    final diagnostics = DashboardDiagnostics(
      probeFactory: (_, _) => Dio()..httpClientAdapter = adapter,
    )..configure(_direct, visible: true);
    addTearDown(diagnostics.dispose);
    await tester.pumpWidget(_checks(diagnostics));
    await tester.tap(find.byTooltip('Latency Test'));
    for (final service in DashboardServiceGroup.essentials.services) {
      await tester.pump(const Duration(milliseconds: 1));
      expect(replies.where((reply) => !reply.isCompleted), hasLength(1));
      expect(adapter.requests.last.uri.toString(), service.url);
      replies.last.complete(ResponseBody.fromString('', 204));
    }
    await tester.pumpAndSettle();
    expect(diagnostics.checking, isFalse);
    expect(diagnostics.canMeasureCurrent, isFalse);
    expect(adapter.closed, isTrue);
    for (final service in DashboardServiceGroup.essentials.services) {
      expect(diagnostics.observation(service)?.status, 204);
    }
  });

  testWidgets('changing the selected route cancels and clears stale results', (
    tester,
  ) async {
    final pending = Completer<ResponseBody>();
    final first = _ProbeAdapter((_) => pending.future);
    final second = _ProbeAdapter((_) => ResponseBody.fromString('', 204));
    final routes = <(bool, int)>[];
    final diagnostics = DashboardDiagnostics(
      probeFactory: (proxy, port) {
        routes.add((proxy, port));
        return Dio()..httpClientAdapter = proxy ? second : first;
      },
    )..configure(_direct, visible: true);
    addTearDown(diagnostics.dispose);
    await tester.pumpWidget(_checks(diagnostics));
    final google = find.byKey(const ValueKey(DashboardService.google));
    await tester.tap(google);
    await tester.pump(const Duration(milliseconds: 1));
    expect(first.requests, hasLength(1));
    ProxySelectionEvents.applied('fixture');
    await tester.pump();
    expect(first.closed, isTrue);
    pending.complete(ResponseBody.fromString('', 204));
    await tester.pumpAndSettle();
    expect(diagnostics.observation(DashboardService.google), isNull);
    diagnostics.configure(_proxy, visible: true);
    await tester.pump();
    await tester.tap(google);
    await tester.pumpAndSettle();
    expect(routes, [(false, 0), (true, 7891)]);
    expect(second.requests.single.uri.host, 'www.google.com');
    expect(find.textContaining(' ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a system dialog does not truncate a visible service group', (
    tester,
  ) async {
    final pending = Completer<ResponseBody>();
    final adapter = _ProbeAdapter((_) async {
      if (!pending.isCompleted) await pending.future;
      return ResponseBody.fromString('', 204);
    });
    final diagnostics = DashboardDiagnostics(
      probeFactory: (_, _) => Dio()..httpClientAdapter = adapter,
    )..configure(_direct, visible: true);
    addTearDown(diagnostics.dispose);
    final lifecycle = AppLifecycle.instance;
    addTearDown(
      () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
    );
    await tester.pumpWidget(_checks(diagnostics));
    await tester.tap(find.byTooltip('Latency Test'));
    await tester.pump();
    lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(diagnostics.ready, isFalse);
    expect(diagnostics.checking, isTrue);
    pending.complete(ResponseBody.fromString('', 204));
    await tester.pumpAndSettle();
    expect(adapter.closed, isTrue);
    for (final service in DashboardServiceGroup.essentials.services) {
      expect(diagnostics.observation(service)?.status, 204);
    }
    await diagnostics.checkServices(DashboardService.google);
    expect(
      adapter.requests,
      hasLength(DashboardServiceGroup.essentials.services.length),
    );
  });

  testWidgets(
    'hiding the app closes the service client and leaves the card idle',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final adapter = _ProbeAdapter((_) => pending.future);
      final diagnostics = DashboardDiagnostics(
        probeFactory: (_, _) => Dio()..httpClientAdapter = adapter,
      )..configure(_direct, visible: true);
      addTearDown(diagnostics.dispose);
      final lifecycle = AppLifecycle.instance;
      addTearDown(
        () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
      );
      await tester.pumpWidget(_checks(diagnostics));
      await tester.tap(find.byKey(const ValueKey(DashboardService.google)));
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
      pending.complete(ResponseBody.fromString('', 204));
      await tester.pumpAndSettle();
      expect(adapter.closed, isTrue);
      expect(diagnostics.checking, isFalse);
      expect(diagnostics.observation(DashboardService.google), isNull);
    },
  );
}
