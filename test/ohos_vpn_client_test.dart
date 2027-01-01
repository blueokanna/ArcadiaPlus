import 'dart:async';
import 'dart:convert';

import 'package:arcadiaplus/src/services/core_speed_test.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:arcadiaplus/src/services/ohos_vpn_client.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/utils/applied_configuration.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> sample(
  String session, {
  String upload = '9007199254740993',
}) => {
  'session': session,
  'profileId': '配置/a',
  'data': jsonEncode({
    'fingerprint': AppliedConfiguration.fingerprint('{"inbounds":[]}'),
    'mode': 1,
    'direct_upload': upload,
    'direct_download': '2',
    'proxy_upload': '1',
    'proxy_download': '37',
    'upload_speed': '12',
    'download_speed': '50',
    'total_connections': '18446744073709551615',
    'active_connections': '3',
  }),
};

Map<String, Object> row(String id) => {
  'id': id,
  'inbound_tag': 'tun',
  'outbound_tag': 'DIRECT',
  'host': '测试.example',
  'destination_port': 443,
  'protocol': 'tls',
  'network': 'tcp',
  'upload_bytes': '18446744073709551615',
  'download_bytes': '9007199254740993',
  'start_time': '1712894321890',
  'rule': 'MATCH',
  'rule_payload': '',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.arcadiaplus/ohos_proxy');
  const client = OhosVpnClient(channel, 'active');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a connection window follows byte continuations and discards obsolete replies', () async {
    final arguments = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final cursor = (call.arguments as Map)['argument'] as String;
      arguments.add(cursor);
      if (cursor == 'window:20') {
        return jsonEncode({
          'offset': 20,
          'total': 23,
          'rows': [row('a')],
          'next': '4',
        });
      }
      return jsonEncode({
        'rows': [row('b'), row('c')],
      });
    });
    final page = await client.connectionWindow(
      offset: 20,
      isCurrent: () => true,
    );
    expect(arguments, ['window:20', '4']);
    expect(page.rows.map((c) => c.id), ['active/a', 'active/b', 'active/c']);
    expect(page.total, 23);
    final stale = await client.connectionWindow(
      offset: 20,
      isCurrent: () => false,
    );
    expect(stale.rows, isEmpty);
    expect(arguments.last, 'window:20');
  });

  test('VPN probe selection, measurements and cancellation stay in the owning process', () async {
    final diagnostics =
        DashboardDiagnostics(
          coreFactory: () => throw StateError('unexpected local probe'),
          proxyTags: () => throw StateError('unexpected local engine'),
        )..configure(
          null,
          visible: true,
          coreAvailable: true,
          proxyRunning: true,
          vpn: client,
        );
    addTearDown(diagnostics.dispose);
    final selected = <String?>[];
    final cancellations = <String>[];
    final late = Completer<String>();
    final started = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      expect(args['session'], 'active');
      final argument = args['argument'] as String?;
      switch (call.method) {
        case 'speed-tags':
          return argument == null
              ? '{"tags":["A"],"next":"1"}'
              : '{"tags":["出口"]}';
        case 'speed-prepare':
          selected.add(jsonDecode(argument!) as String?);
          return selected.length.toString();
        case 'speed-run':
          expect(argument, selected.length.toString());
          if (selected.length == 3) {
            started.complete();
            return late.future;
          }
          return jsonEncode({
            'path': selected.last == null ? 'direct' : 'proxy',
            'tag': selected.last,
            'ip': '2001:db8::1',
            'city': 'Exit',
            'isp': 'ISP',
            'server_operator': 'Cloudflare',
            'server_city': 'Site',
            'colo': 'TST',
            'latency_ms': 1.25,
            'download_mbps': 25,
            'upload_mbps': 12,
            'download_bytes': 8 << 20,
            'upload_bytes': 2 << 20,
          });
        case 'speed-cancel':
          cancellations.add(argument!);
          return 'true';
        default:
          fail('Unexpected ${call.method}');
      }
    });
    await diagnostics.measureDirect();
    await diagnostics.measureProxy((tags) async {
      expect(tags, ['A', '出口']);
      return tags.last;
    });
    expect(selected, [null, '出口']);
    expect(diagnostics.reading(SpeedPath.proxy).tag, '出口');
    expect(
      diagnostics.reading(SpeedPath.direct).identity?.report.ip,
      '2001:db8::1',
    );
    expect(
      diagnostics.reading(SpeedPath.proxy).site,
      'Cloudflare · Site · TST',
    );
    final pending = diagnostics.measureDirect();
    await started.future;
    diagnostics.configure(
      null,
      visible: true,
      coreAvailable: true,
      proxyRunning: true,
      vpn: const OhosVpnClient(channel, 'new'),
    );
    late.complete('{}');
    await pending;
    expect(cancellations, ['3']);
    expect(diagnostics.reading(SpeedPath.direct).phase, SpeedTestPhase.idle);
  });

  test(
    'cancelling while a VPN ticket is in transit never dispatches a worker',
    () async {
      final pending = Completer<String>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'speed-prepare') return pending.future;
        expect((call.arguments as Map)['argument'], '34');
        return 'true';
      });
      final test = VpnSpeedTest(client);
      final result = test.measure('edge');
      test.cancel();
      pending.complete('34');
      await expectLater(result, throwsStateError);
      expect(calls, ['speed-prepare', 'speed-cancel']);
    },
  );

  test(
    'invalid cursors and a direct result for a VPN proxy fail closed',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'speed-tags'
            ? '{"tags":["A"],"next":"11"}'
            : '{"path":"direct"}',
      );
      await expectLater(client.speedProxyTags(), throwsFormatException);
      await expectLater(
        client.measureSpeed('1', 'edge'),
        throwsFormatException,
      );
    },
  );

  test('only matching rollback content is trusted and uint64 survives IPC', () {
    final status = OhosVpnSnapshot.decode(sample('active'));
    expect(
      AppliedConfiguration('{"inbounds":[]}')
          .matchesFingerprint(status.fingerprint),
      isTrue,
    );
    expect(
      AppliedConfiguration('{}').matchesFingerprint(status.fingerprint),
      isFalse,
    );
    expect(status.traffic.upload, BigInt.parse('9007199254740994'));
    expect(status.traffic.download, BigInt.from(39));
    expect(status.totalConnections, (BigInt.one << 64) - BigInt.one);
    for (final invalid in ['-1', '18446744073709551616', '1.5']) {
      expect(
        () => OhosVpnSnapshot.decode(sample('active', upload: invalid)),
        throwsFormatException,
      );
    }
  });

  test('one live sample serves concurrent readers and a timeout preserves the session', () async {
    final platform = PlatformProxyService.instance;
    final changes = <bool>[];
    platform.onVpnStatusChanged = changes.add;
    addTearDown(() => platform.onVpnStatusChanged = null);
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'vpnSnapshot');
      switch (++requests) {
        case 1:
          return sample('active');
        case 2:
          throw PlatformException(code: 'vpn_status');
        case 3:
          return sample('replacement');
        default:
          return null;
      }
    });
    final results = await Future.wait([
      platform.sampleOhosVpn(),
      platform.sampleOhosVpn(),
    ]);
    expect(requests, 1);
    expect(results.first, same(results.last));
    expect(platform.currentProxyMode, ProxyMode.global);
    final previous = platform.ohosClient;
    await expectLater(
      platform.sampleOhosVpn(),
      throwsA(isA<PlatformException>()),
    );
    expect(platform.ohosClient, same(previous));
    expect(changes, isEmpty);
    await platform.sampleOhosVpn();
    expect(await platform.stopOhosSession('active'), isFalse);
    expect(platform.ohosClient?.session, 'replacement');
    await platform.sampleOhosVpn();
    expect(platform.ohosClient, isNull);
    expect(platform.tunModeEnabled, isFalse);
    expect(changes, [false]);
  });

  test(
    'pages stay bound to the same extension and preserve counters',
    () async {
      final cursors = <String?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'connections');
        final args = call.arguments as Map;
        expect(args['session'], 'active');
        cursors.add(args['argument'] as String?);
        return jsonEncode({
          'rows': [row('conn-${cursors.length}')],
          if (cursors.length == 1) 'next': '73',
        });
      });
      final rows = await client.connections(isCurrent: () => true);
      expect(cursors, [null, '73']);
      expect(rows.map((r) => r.id), ['active/conn-1', 'active/conn-2']);
      expect(rows.first.uploadBytes, (BigInt.one << 64) - BigInt.one);
      expect(rows.last.downloadBytes, BigInt.parse('9007199254740993'));
    },
  );

  test(
    'rule windows and searches use the extension and preserve live hit counts',
    () async {
      final requests = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'rules');
        final args = call.arguments as Map;
        expect(args['session'], 'active');
        final query = jsonDecode(args['argument'] as String) as Map;
        requests.add(query);
        final start = query['offset'] as int;
        return jsonEncode({
          'total': 3,
          'offset': start.clamp(0, 3),
          'total_matches': '18446744073709551615',
          'rows': [
            if (start < 3)
              {
                'rule_type': 'DOMAIN',
                'payload': '规则-$start',
                'outbound': '线路',
                'matched_count': '9007199254740993',
              },
          ],
        });
      });
      final page = await client.ruleWindow(
        offset: 1,
        limit: 200,
        refresh: true,
      );
      expect(page.rules.map((rule) => rule.payload), ['规则-1', '规则-2']);
      expect(page.totalMatches, (BigInt.one << 64) - BigInt.one);
      expect(page.rules.last.matchedCount, BigInt.parse('9007199254740993'));
      expect(requests.map((request) => request['refresh']), [true, false]);
      final found = await client.searchRules(needle: '规则', limit: 2);
      expect(found.truncated, isTrue);
      expect(found.matched, 3);
      expect(found.rules.length, 2);
      expect(requests.last['needle'], '规则');
      expect(requests.last['limit'], 1);
      final pastEnd = await client.ruleWindow(
        offset: 4,
        limit: 10,
        refresh: false,
      );
      expect(pastEnd.offset, 3);
      expect(pastEnd.rules, isEmpty);
    },
  );

  test('rule reads reject a stalled window and stop on session loss', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (++calls > 1) throw PlatformException(code: 'vpn_session');
      return jsonEncode({
        'total': 2,
        'offset': 0,
        'total_matches': '0',
        'rows': [],
      });
    });
    await expectLater(
      client.ruleWindow(offset: 0, limit: 2, refresh: false),
      throwsFormatException,
    );
    await expectLater(
      client.searchRules(needle: 'x', limit: 10),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, 2);
  });

  test(
    'a reused native ID cannot be closed from an old detail sheet',
    () async {
      final closed = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'connections') {
          return jsonEncode({
            'rows': [row('conn-1')],
          });
        }
        closed.add((call.arguments as Map)['argument'] as String);
        return 'true';
      });
      final connection = (await client.connections(isCurrent: () => true))
          .single;
      const replacement = OhosVpnClient(channel, 'next');
      expect(await replacement.close(connection.id), isFalse);
      expect(await client.close(connection.id), isTrue);
      expect(closed, ['conn-1']);
    },
  );

  test('discard during a page fetch releases the partial snapshot', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return calls == 1
          ? jsonEncode({
              'rows': [row('conn-1')],
              'next': '2',
            })
          : 'obsolete';
    });
    expect(await client.connections(isCurrent: () => calls < 2), isEmpty);
    expect(calls, 2);
  });

  test('failed close and unconfirmed selector replies are never reported as success', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      expect((call.arguments as Map)['session'], 'active');
      if (call.method == 'selector') {
        throw PlatformException(code: 'vpn_session');
      }
      return 'false';
    });
    expect(await client.close(''), isFalse);
    expect(await client.close('active/conn-4'), isFalse);
    await expectLater(client.closeAll(), throwsStateError);
    await expectLater(
      client.selector('线路', '香港'),
      throwsA(isA<PlatformException>()),
    );
    expect(methods, ['close', 'close-all', 'selector']);
  });
}
