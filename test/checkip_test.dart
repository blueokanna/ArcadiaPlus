import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/checkip.dart';
import 'package:arcadiaplus/src/services/exit_ip_service.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/exit_globe.dart';
import 'package:arcadiaplus/src/widgets/ip_assessment_card.dart';
import 'package:dio/dio.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/test_fonts.dart';

// Reduced Nuxt reference graph, including the separate identity consensus.
String page(
  String ip, {
  String? riskIp,
  String? riskAsn,
  num score = 37,
  num ratio = .75,
}) {
  final data = <Object?>[];
  int ref(Object? value) {
    data.add(value);
    return data.length - 1;
  }

  ref({
    'ip': ref(ip),
    'ipData': ref({
      'ip': ref(ip),
      'asn': ref('AS64501'),
      'asn_organization': ref('Test ASN'),
      'organization': ref('Test provider'),
      'ip_type': ref('Residential'),
      'is_native': ref(false),
      'risk_score': ref(72),
      'longitude': ref(-120.12),
      'latitude': ref(36.45),
    }),
    'riskSnapshot': ref({
      'ip': ref(riskIp ?? ip),
      'risk_score': ref(score),
      'confidence': ref(82),
      'risk_level': ref('medium'),
      'data_status': ref('partial'),
      'network_identity': ref({
        'asn': ref({'value': ref(riskAsn ?? 'AS64501')}),
      }),
      'network_usage': ref({
        'consensus': ref('datacenter'),
        'consensus_ratio': ref(ratio),
      }),
      'coefficients': ref({
        'available_source_count': ref(7),
        'total_source_count': ref(9),
      }),
    }),
  });
  return '<script id="__NUXT_DATA__" type="application/json">${jsonEncode(data)}</script>';
}

const radar = {
  'status': 'ok',
  'scope': 'http_requests_observed_by_cloudflare',
  'asn': 'AS64501',
  'human': 62.5,
  'bot': 37.5,
  'window': '7d',
};

const exitIpv6 = '2001:db8:1111:2222:3333:4444:5555:6666';

class _Probe implements HttpClientAdapter {
  final requests = <Uri>[];
  final redirects = <bool>[];
  final lateV6 = Completer<ResponseBody>();
  bool closed = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    redirects.add(options.followRedirects);
    if (options.uri.host.contains('ipv6')) return lateV6.future;
    final text = switch (options.uri.path) {
      '/json' => '{"ip":"$exitIpv6"}',
      '/ip/$exitIpv6/' => page(exitIpv6),
      '/api/asn/traffic' => jsonEncode(radar),
      _ => '{"ip":"203.0.113.12"}',
    };
    return ResponseBody.fromString(text, 200);
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

void main() {
  testWidgets('only the visible exit overlay pulses and pressure stops it', (
    tester,
  ) async {
    final cache = ImageCache();
    addTearDown(() => AppMemoryPolicy.configure(cache));
    Future<void> mount({bool visible = true, bool reduce = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: TickerMode(
              enabled: visible,
              child: MediaQuery(
                data: MediaQueryData(disableAnimations: reduce),
                child: const Center(
                  child: SizedBox.square(
                    dimension: 140,
                    child: ExitGlobe(
                      coordinates: (latitude: 20.0, longitude: 30.0),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    await mount();
    final paints = tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(ExitGlobe),
            matching: find.byType(CustomPaint),
          ),
        )
        .toList();
    expect(paints, hasLength(2));
    var background = 0, foreground = 0;
    void land() => background++;
    void marker() => foreground++;
    paints.first.painter!.addListener(land);
    paints.last.painter!.addListener(marker);
    await tester.pump(const Duration(milliseconds: 100));
    expect(background, 0);
    expect(foreground, 2);
    AppMemoryPolicy.sample(cache, null, pressure: true);
    await tester.pump(const Duration(seconds: 1));
    expect(foreground, 2);
    AppMemoryPolicy.configure(cache);
    await mount(visible: false);
    await tester.pump(const Duration(seconds: 1));
    await mount(reduce: true);
    await tester.pump(const Duration(seconds: 1));
    expect(foreground, 2);
    await mount();
    await tester.pump(const Duration(milliseconds: 50));
    expect(foreground, 3);
    paints.first.painter!.removeListener(land);
    paints.last.painter!.removeListener(marker);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  for (final (width, scale) in [
    (320.0, 1.0),
    (335.0, 1.0),
    (360.0, 1.0),
    (360.0, 2.0),
  ]) {
    testWidgets('long IPv4 address on a $width dp phone at $scale', (
      tester,
    ) async {
      const address = '198.181.222.123';
      const ipv6 = '2001:0db8:1111:2222:3333:4444:5555:6666';
      final controller = ExitIpController()
        ..ipv6 = ExitIpReport(
          ip: ipv6,
          source: 'CheckIP',
          checkedAt: DateTime.utc(2026, 12, 30),
        )
        ..ipv4 = ExitIpReport(
          ip: address,
          source: 'Fixture',
          checkedAt: DateTime.utc(2026, 12, 30),
        );
      addTearDown(controller.dispose);
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: MaterialApp(
            theme: AppTheme.createTheme(
              AppTheme.defaultTheme,
              Brightness.light,
            ),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 780),
                  textScaler: TextScaler.linear(scale),
                ),
                child: const SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: IpAssessmentCard(),
                ),
              ),
            ),
          ),
        ),
      );
      final value = find.byWidgetPredicate(
        (widget) =>
            widget is Text && (widget.semanticsLabel ?? widget.data) == address,
      );
      expect(value, findsOneWidget);
      expect(find.byType(ExitGlobe), findsOneWidget);
      expect(tester.widget<Text>(value).maxLines, 1);
      expect(tester.widget<Text>(find.text(ipv6)).softWrap, isFalse);
      expect(
        tester.getTopLeft(value).dy,
        lessThan(tester.getTopLeft(find.text(ipv6)).dy),
      );
      final before = tester.getTopLeft(find.text(ipv6)).dx;
      await tester.drag(
        find.byKey(const ValueKey(ipv6)),
        const Offset(-140, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(ipv6)).dx, lessThan(before));
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byTooltip('Copy IPv4'));
      expect(copied, address);
      await tester.tap(find.byTooltip('Copy IPv6'));
      expect(copied, ipv6);
      expect(tester.takeException(), isNull);
    });
  }
  const ip = '203.0.113.3';
  Future<CheckIpAssessment?> parse(String html, [String target = ip]) =>
      CheckIpAssessment.parse(
        Stream.value(utf8.encode(html)),
        InternetAddress(target),
      );

  test('schema changes, mismatched snapshots and invalid scores degrade independently', () async {
    expect(await parse('<html/>'), isNull);
    expect(await parse(page(ip), '203.0.113.4'), isNull);
    for (final raw in [
      page(ip, riskIp: '203.0.113.4'),
      page(ip, riskAsn: 'AS64502'),
      page(ip, score: 101, ratio: 1.1),
    ]) {
      final result = (await parse(raw))!;
      expect(result.overall, isNull);
      expect(result.agreement, isNull);
      expect(result.score, 72);
    }
    final result = (await parse(page(ip)))!;
    expect(result.partial, isTrue);
    expect(result.networkLabel, 'DataCenter');
    expect(result.ipType, 'Residential');
    expect(result.native, isFalse);
    expect(result.sources, '7/9');
    expect(result.agreement, 75);
    for (final payload in [
      {'stale': true},
      {'asn': 'AS64502'},
      {'bot': 100},
      {'status': 'no_data'},
      {'scope': 'private'},
    ]) {
      expect(parseAsnTraffic({...radar, ...payload}, 'AS64501'), isNull);
    }
  });

  test('snapshot delimiters and UTF-8 may span arbitrary chunks', () async {
    final html = 'id="__NUXT_DA${page(ip)}${page('203.0.113.4')}';
    final bytes = utf8.encode(html.replaceFirst('Test ASN', '测试 </scri 目录'));
    final parts = bytes.expand(
      (b) => [
        Uint8List(0),
        Uint8List.fromList([b]),
      ],
    );
    final result = await CheckIpAssessment.parse(
      Stream.fromIterable(parts),
      InternetAddress(ip),
    );
    expect(result?.owner, '测试 </scri 目录');
    expect(result?.overall, 37);
    final complete = page(ip);
    for (var cut = 1; cut <= '</script>'.length; cut++) {
      expect(await parse(complete.substring(0, complete.length - cut)), isNull);
    }
  });

  test('snapshot limit counts HTML before and after the JSON script', () async {
    final script = utf8.encode(page(ip));
    final padding = Uint8List(1536 * 1024 - script.length);
    Future<CheckIpAssessment?> run(List<Uint8List> parts) =>
        CheckIpAssessment.parse(
          Stream.fromIterable(parts),
          InternetAddress(ip),
        );
    expect((await run([padding, script]))?.overall, 37);
    await expectLater(
      run([padding, script, Uint8List(1)]),
      throwsFormatException,
    );
    await expectLater(
      run([Uint8List(1), padding, script]),
      throwsFormatException,
    );
  });

  test(
    'corrupt snapshots and interrupted responses never publish data',
    () async {
      final address = InternetAddress(ip);
      await expectLater(
        parse('<script id="__NUXT_DATA__">[</script>'),
        throwsFormatException,
      );
      final invalid = utf8.encode(page(ip));
      invalid[invalid.indexOf(91) + 1] = 255;
      await expectLater(
        CheckIpAssessment.parse(Stream.value(invalid), address),
        throwsFormatException,
      );
      var cancelled = false;
      final stream = StreamController<Uint8List>(
        onCancel: () => cancelled = true,
      );
      addTearDown(stream.close);
      final pending = CheckIpAssessment.parse(stream.stream, address);
      stream.add(utf8.encode(page(ip)));
      stream.addError(const SocketException('connection interrupted'));
      await expectLater(pending, throwsA(isA<SocketException>()));
      expect(cancelled, isTrue);
    },
  );

  test('overflow stops reading a response without waiting for EOF', () async {
    var cancelled = false;
    final stream = StreamController<Uint8List>(
      onCancel: () => cancelled = true,
    );
    addTearDown(stream.close);
    final pending = CheckIpAssessment.parse(stream.stream, InternetAddress(ip));
    stream.add(Uint8List(1536 * 1024 + 1));
    await expectLater(pending, throwsFormatException);
    expect(cancelled, isTrue);
  });

  test('download limit applies to streamed response bytes', () async {
    final client = Dio()..httpClientAdapter = _Probe();
    addTearDown(() => client.close(force: true));
    await expectLater(
      readProbe(client, Uri.https('checkip.com', '/json'), limit: 3),
      throwsFormatException,
    );
  });

  testWidgets(
    'IPv6 CheckIP wins over a late secondary result and IPv4 stays separate',
    (tester) async {
      final cache = ImageCache();
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppMemoryPolicy.sample(cache, 275000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(AppMemoryPolicy.underPressure.value, isFalse);
      final adapter = _Probe();
      final controller = ExitIpController(
        clientFactory: (_, _) => Dio()..httpClientAdapter = adapter,
      );
      addTearDown(controller.dispose);
      controller.configure(useProxy: true, port: 0, active: true);
      await tester.pump();
      expect(adapter.requests, isEmpty);
      controller.configure(useProxy: true, port: 7891, active: true);
      await tester.pump(const Duration(milliseconds: 1));
      adapter.lateV6.complete(
        ResponseBody.fromString('{"ip":"2001:db8::2"}', 200),
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(
        controller.ipv4?.ip,
        '203.0.113.12',
        reason:
            '${adapter.requests}, ${controller.report?.ip}, ${controller.loading}',
      );
      expect(controller.report?.ip, exitIpv6);
      expect(controller.report?.traffic?.human, 62.5);
      expect(controller.report?.network, IpNetworkKind.hosting);
      expect(controller.ipv4?.assessment, isNull);
      expect(controller.loading, isFalse);
      expect(adapter.redirects, everyElement(isFalse));
      expect(
        adapter.requests
            .where((uri) => uri.host == 'checkip.com')
            .map((uri) => uri.path),
        ['/json', '/ip/$exitIpv6/', '/api/asn/traffic'],
      );
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(2)),
                child: SingleChildScrollView(child: IpAssessmentCard()),
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('Data center'), findsOneWidget);
      expect(
        find.textContaining('Overall risk', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Exit details'), findsNothing);
      expect(find.text(exitIpv6), findsOneWidget);
      expect(find.text('203.0.113.12'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);
      expect(find.textContaining('7/9'), findsOneWidget);
      expect(find.textContaining('Cloudflare Radar'), findsOneWidget);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final copy = find.byTooltip('Copy IPv6');
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      expect(copied, exitIpv6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('OS pressure keeps address lookups and defers extra downloads', (
    tester,
  ) async {
    final cache = ImageCache();
    addTearDown(() => AppMemoryPolicy.configure(cache));
    AppMemoryPolicy.sample(cache, null, pressure: true);
    final adapter = _Probe();
    final controller = ExitIpController(
      clientFactory: (_, _) => Dio()..httpClientAdapter = adapter,
    );
    addTearDown(controller.dispose);
    controller.configure(useProxy: false, port: 0, active: true);
    adapter.lateV6.complete(
      ResponseBody.fromString('{"ip":"2001:db8::2"}', 200),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.ipv4?.ip, '203.0.113.12');
    expect(controller.ipv6?.ip, exitIpv6);
    expect(controller.loading, isFalse);
    expect(controller.report?.assessment, isNull);
    expect(
      adapter.requests.where((uri) => uri.host == 'checkip.com'),
      hasLength(1),
    );
  });

  testWidgets('lookup deadline releases sockets and rejects late responses', (
    tester,
  ) async {
    final adapter = _Probe();
    final controller = ExitIpController(
      clientFactory: (_, _) => Dio()..httpClientAdapter = adapter,
    );
    addTearDown(controller.dispose);
    controller.configure(useProxy: false, port: 0, active: true);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(seconds: 25));
    expect(adapter.closed, isTrue);
    expect(controller.loading, isFalse);
    adapter.lateV6.complete(
      ResponseBody.fromString('{"ip":"2001:db8::5"}', 200),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.report?.ip, exitIpv6, reason: '${adapter.requests}');
  });

  final snapshot = Platform.environment['ARCADIA_CHECKIP_PUBLIC_FIXTURE'];
  if (snapshot != null) {
    test(
      'public CheckIP detail page for the Cloudflare anycast address',
      () async {
        final result = (await CheckIpAssessment.parse(
          File(snapshot).openRead().map(Uint8List.fromList),
          InternetAddress('1.1.1.1'),
        ))!;
        expect(result.asn, 'AS13335');
        expect(result.networkLabel, isNotEmpty);
        expect(result.overall, inInclusiveRange(0, 100));
      },
    );
  }
}
