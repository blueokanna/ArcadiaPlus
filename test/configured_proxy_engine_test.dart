import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/services/proxy_selection_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

import 'support/proxy_engine_fake.dart';

class _SessionEngine extends FakeEngine {
  _SessionEngine(this.target);
  final FakeEngine target;

  @override
  Future<T> transaction<T>(Future<T> Function(ProxyEngine engine) action) =>
      action(target);
}

Future<void> flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEngine native;
  late ConfiguredProxyEngine engine;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    native = FakeEngine()..isReady = true;
    engine = ConfiguredProxyEngine(native);
  });
  tearDown(() {
    engine.dispose();
    native.dispose();
  });

  test(
    'loaded FFI does not authorize selection before configuration',
    () async {
      final provider = ProxiesProvider(engine: engine)..loadFromYaml(config());
      addTearDown(provider.dispose);
      await provider.selectProxyInGroup('route', 'node2');
      await provider.testAllLatencies();
      expect(native.calls, isEmpty);
      expect(native.measures, isEmpty);
      expect(provider.error, isNull);
      expect(provider.getSelectedProxyForGroup('route'), 'node2');
      expect(
        (await SharedPreferences.getInstance()).getString(
          'selected_proxy_route',
        ),
        'node2',
      );

      final installation = Completer<void>();
      final task = engine.configure(null, (_) => installation.future);
      await flush();
      expect(provider.canTestLatency, isFalse);
      expect(native.calls, isEmpty);
      installation.complete();
      await task;
      await flush();
      expect(provider.canTestLatency, isTrue);
      expect(native.selections['route'], 'node2');
      expect(provider.error, isNull);
    },
  );

  test(
    'selection and recovery both use the engine bound to the transaction',
    () async {
      final dispatch = _SessionEngine(native)..isReady = true;
      final configured = ConfiguredProxyEngine(dispatch);
      addTearDown(dispatch.dispose);
      addTearDown(configured.dispose);
      await configured.configure('profile', (_) async {});
      native.selections['route'] = 'node0';
      native.onSelect = (group, member) async {
        native.selections[group] = member;
        return false;
      };
      final result = await ProxySelectionService(configured)
          .select('route', 'node1', isCurrent: () => true);
      expect(result?.member, 'node0');
      expect(native.calls, ['node1', 'node0']);
      expect(dispatch.calls, isEmpty);
    },
  );

  test('a failed install remains unavailable and can be retried', () async {
    await expectLater(
      engine.configure('a', (_) async => throw StateError('bad config')),
      throwsStateError,
    );
    expect(engine.isReady, isFalse);
    await engine.configure('a', (_) async {});
    expect(engine.supportsProfile('a'), isTrue);
    expect(engine.supportsProfile('b'), isFalse);
    await engine.stop(() async {});
    expect(engine.isReady, isFalse);
  });

  test(
    'only a confirmed Android stop retires the configured profile',
    () async {
      await engine.configure('live', (_) async {});
      expect(await engine.stopIf(() async => false), isFalse);
      expect(engine.supportsProfile('live'), isTrue);
      await expectLater(
        engine.stopIf(() async => throw StateError('stale')),
        throwsStateError,
      );
      expect(engine.supportsProfile('live'), isTrue);
      final gate = Completer<bool>();
      final stopping = engine.stopIf(() => gate.future);
      var replaced = false;
      final replacing = engine.configure('next', (_) async {
        expect(engine.isReady, isFalse);
        replaced = true;
      });
      await flush();
      expect(replaced, isFalse);
      gate.complete(true);
      expect(await stopping, isTrue);
      await replacing;
      expect(engine.supportsProfile('next'), isTrue);
    },
  );

  test(
    'selection rollback finishes before a configuration replacement',
    () async {
      await engine.configure('a', (_) async {});
      native.selections['route'] = 'node0';
      final gate = native.selectGate = Completer<bool>();
      final selection = ProxySelectionService(engine)
          .select('route', 'node1', isCurrent: () => true);
      await flush();
      var replaced = false;
      final reload = engine.configure('b', (_) async {
        replaced = true;
        native.selections['route'] = 'new-profile-node';
      });
      await flush();
      expect(replaced, isFalse);
      gate.complete(false);
      expect((await selection)!.member, 'node0');
      await reload;
      expect(native.selections['route'], 'new-profile-node');
    },
  );

  test(
    'a preview of another profile cannot mutate the configured engine',
    () async {
      await engine.configure('running-profile', (_) async {});
      final provider = ProxiesProvider(engine: engine)..loadFromYaml(config());
      addTearDown(provider.dispose);
      await provider.selectProxyInGroup('route', 'node1');
      expect(provider.canTestLatency, isFalse);
      expect(native.calls, isEmpty);
      expect(provider.getSelectedProxyForGroup('route'), 'node1');
    },
  );

  test('automatic strategies never receive manual selector writes', () async {
    final provider = ProxiesProvider(engine: native)
      ..loadFromYaml('''
${config()}
  - {name: automatic, type: url-test, proxies: [node0, node1]}
  - {name: recovery, type: fallback, proxies: [node0, node1]}
  - {name: balanced, type: load-balance, proxies: [node0, node1]}
''');
    addTearDown(provider.dispose);
    await flush();
    for (final group in ['automatic', 'recovery', 'balanced']) {
      await provider.selectProxyInGroup(group, 'node1');
      expect(provider.getSelectedProxyForGroup(group), isNull);
      expect(native.selections.containsKey(group), isFalse);
    }
    expect(provider.error, isNull);
  });

  test(
    'the native core probes a local profile before starting listeners',
    () async {
      await RustLib.init();
      addTearDown(RustLib.dispose);
      addTearDown(core.stopCorduit);
      final peer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => peer.close(force: true));
      final pinned = await HttpServer.bind(
        InternetAddress.loopbackIPv6,
        0,
        v6Only: true,
      );
      addTearDown(() => pinned.close(force: true));
      final methods = <String>[];
      Future<void> respond(HttpRequest request) async {
        methods.add('${request.method} ${request.connectionInfo!.localPort}');
        final socket = await request.response.detachSocket(writeHeaders: false);
        try {
          socket.write('HTTP/1.1 200 Connection Established\r\n\r\n');
          await socket.flush();
          await for (final _ in socket) {
            socket.write(
              'HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n',
            );
            await socket.flush();
            break;
          }
        } finally {
          socket.destroy();
        }
      }

      peer.listen(respond);
      pinned.listen(respond);
      final profile =
          '''
dns:
  enable: false
  ipv6: true
  fake-ip-range: 'fd00::/64'
  proxy-server-hosts: {edge.fixture.invalid: '::1'}
proxies:
  - {name: local-node, type: http, server: 127.0.0.1, port: ${peer.port}}
  - {name: pinned-node, type: http, server: edge.fixture.invalid, port: ${pinned.port}}
proxy-groups:
  - {name: local-group, type: select, proxies: [local-node, pinned-node], url: 'http://latency.fixture.invalid/probe'}
rules: ['MATCH,DIRECT']
''';
      final configured = ConfiguredProxyEngine(const ReadyNativeEngine());
      addTearDown(configured.dispose);
      final provider = ProxiesProvider(
        engine: configured,
        prepareEngine: (id) => configured.configure(
          id,
          (_) => core.initializeCorduit(
            configJson: ConfigConverter.convertLatencyCandidate((
              profile,
              GeneralSettings(),
              DnsSettings(),
              const [],
              false,
            ))!,
          ),
        ),
      )..loadFromYaml(profile);
      addTearDown(provider.dispose);
      expect(provider.canTestLatency, isFalse);
      for (final tag in ['local-node', 'pinned-node']) {
        await provider.testLatency(tag);
        expect(
          provider.getLatency(tag)?.isSuccess,
          isTrue,
          reason: provider.error ?? provider.getLatency(tag)?.error,
        );
      }
      expect(methods, ['CONNECT ${peer.port}', 'CONNECT ${pinned.port}']);
      methods.clear();
      const group = 'local-group';
      await provider.syncSelectionsToRust();
      expect(await configured.selected(group), 'local-node');
      await provider.testAllLatencies();
      expect(
        methods,
        unorderedEquals(['CONNECT ${peer.port}', 'CONNECT ${pinned.port}']),
      );
      final local = provider.getLatency('local-node')!.latencyMs!;
      final pinnedMs = provider.getLatency('pinned-node')!.latencyMs!;
      final best = provider.lowestLatency!;
      expect(best.proxyName, local <= pinnedMs ? 'local-node' : 'pinned-node');
      // Timings can tie on loopback. Confirm the recommendation leaves the
      // selector untouched, then exercise a real switch from the other member.
      expect(await configured.selected(group), 'local-node');
      if (best.proxyName == 'local-node') {
        await provider.selectProxyInGroup(group, 'pinned-node');
        expect(await configured.selected(group), 'pinned-node');
      }
      await provider.selectProxyInGroup(group, best.proxyName);
      expect(await configured.selected(group), best.proxyName);
      expect(provider.error, isNull);
      expect(await core.isProxyRunning(), isFalse);
      expect((await core.getDnsConfig()).enhancedMode, 'normal');
    },
    skip:
        Platform.environment['CALIVENE_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR'] ==
            null
        ? 'Point the native loader at a built ArcadiaPlus bridge'
        : false,
  );
}
