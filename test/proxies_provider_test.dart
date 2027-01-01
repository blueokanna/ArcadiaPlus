import 'dart:async';

import 'package:flutter/painting.dart' show ImageCache;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/services/proxy_selection_events.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';

import 'support/proxy_engine_fake.dart';

Future<void> flush() async {
  for (var i = 0; i < 15; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEngine engine;
  late ProxiesProvider provider;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    engine = FakeEngine();
    provider = ProxiesProvider(engine: engine)..loadFromYaml(config());
  });
  tearDown(() {
    provider.dispose();
    engine.dispose();
  });
  test(
    'a returning page and in-flight measurements keep the shared engine alive',
    () async {
      final activity = <bool>[];
      final page = ProxiesProvider(engine: engine, onViewActivity: activity.add)
        ..loadFromYaml(config())
        ..retainView()
        ..retainView()
        ..releaseView()
        ..releaseView()
        ..retainView();
      addTearDown(page.dispose);
      await flush();
      expect(activity, [true]);
      engine.isReady = true;
      final name = page.proxies.first.name;
      final test = page.testLatency(name);
      await flush();
      expect(engine.measures, contains(name));
      page.releaseView();
      await flush();
      expect(page.config, isNull);
      expect(activity, [true]);
      engine.measures[name]!.complete(14);
      await test;
      expect(activity, [true, false]);
      expect(page.latencyResults, isEmpty);
    },
  );
  test('hidden groups stay routable and visible dialers probe only the public route', () async {
    provider.loadFromYaml('''
proxies:
  - {name: entry, type: socks5, server: first.example, port: 1080}
  - {name: exit, type: http, server: last.example, port: 8080, dialer-proxy: entry}
proxy-groups:
  - {name: internal, type: select, proxies: [entry], hidden: true}
  - {name: visible, type: select, proxies: [exit], timeout: 0}
rules: ['MATCH,internal']
''');
    expect(provider.proxyGroups.map((g) => g.name), ['visible', 'GLOBAL']);
    expect(provider.selectedGroupName, 'visible');
    expect(provider.supportsProbe('internal'), isTrue);
    provider.selectGroup('internal');
    expect(provider.selectedGroupName, 'visible');
    await flush();
    engine.isReady = true;
    final work = provider.testAllLatencies();
    await flush();
    expect(engine.probeTimeouts, {'exit': 5000});
    engine.measures['exit']!.complete(42);
    await work;
    expect(provider.getLatency('exit')?.latencyMs, 42);
  });
  test(
    'the updated IP tunnel stack can probe HTTP on WireGuard and CONNECT-IP',
    () async {
      provider.loadFromYaml('''
proxies:
  - {name: udp, type: masque, server: proxy.invalid, port: 443}
  - {name: ip, type: connect-ip, server: proxy.invalid, port: 443}
  - {name: tunnel, type: wireguard, server: 192.0.2.1, port: 51820, private-key: AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=, public-key: AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=}
proxy-groups:
  - {name: route, type: select, proxies: [udp, ip, tunnel]}
rules: ["NETWORK,udp,route", "MATCH,REJECT"]
''');
      await flush();
      engine.isReady = true;
      provider.selectGroup('route');
      expect(provider.proxies.map((node) => node.name), [
        'udp',
        'ip',
        'tunnel',
      ]);
      expect(provider.hasProbeTargets, isFalse);
      await provider.testAllLatencies();
      await provider.testLatency('udp');
      await provider.testLatency('ip');
      await provider.testLatency('tunnel');
      expect(engine.measures, isEmpty);
      expect(provider.getLatency('udp'), isNull);
      provider.setCoreVersion('Corduit v0.4.8');
      expect(provider.hasProbeTargets, isTrue);
      final batch = provider.testAllLatencies();
      await flush();
      expect(engine.measures.keys, ['ip', 'tunnel']);
      engine.measures['ip']!.complete(26);
      engine.measures['tunnel']!.complete(37);
      await batch;
      expect(provider.getLatency('tunnel')?.latencyMs, 37);
      expect(provider.getLatency('ip')?.latencyMs, 26);
      provider.setCoreVersion('Corduit v0.4.7');
      expect(provider.getLatency('tunnel'), isNull);
      expect(provider.getLatency('ip'), isNull);
      expect(provider.hasProbeTargets, isFalse);
    },
  );
  test(
    'Tsubasa probes require Corduit 0.5.2 and expire on downgrade',
    () async {
      provider.loadFromYaml('''
proxies:
  - {name: tunnel, type: tsubasa, server: 192.0.2.11, port: 15300, password: fixture, ip: 10.1.0.2}
proxy-groups:
  - {name: route, type: select, proxies: [tunnel]}
rules: ['MATCH,route']
''');
      await flush();
      engine.isReady = true;
      provider.selectGroup('route');
      provider.setCoreVersion('Corduit v0.5.1');
      expect(provider.hasProbeTargets, isFalse);
      provider.setCoreVersion('Corduit v0.5.2');
      expect(provider.hasProbeTargets, isTrue);
      final batch = provider.testAllLatencies();
      await flush();
      engine.measures['tunnel']!.complete(19);
      await batch;
      expect(provider.getLatency('tunnel')?.latencyMs, 19);
      provider.setCoreVersion('Corduit v0.5.1');
      expect(provider.getLatency('tunnel'), isNull);
      expect(provider.hasProbeTargets, isFalse);
    },
  );

  test('Corduit 0.4.8 tunnel protocols share the HTTP probe path', () async {
    provider.loadFromYaml('''
proxies:
  - {name: ike, type: ike, server: 192.0.2.10, port: 500, auth: psk, psk: shared-secret}
  - {name: secure, type: sstp, server: sstp.example.com, port: 443, username: reader, password: secret, auth: pap}
  - {name: control, type: ts, auth-key: tskey-test, control-url: https://control.example.com, hostname: arcadia}
  - {name: mesh, type: et, peer: tcp://mesh.example.com:11010, network-name: arcadia, network-secret: shared-secret, secure-mode: true}
proxy-groups:
  - {name: route, type: select, proxies: [ike, secure, control, mesh]}
rules: ["MATCH,route"]
''');
    await flush();
    engine.isReady = true;
    provider.selectGroup('route');
    expect(provider.proxies.map((proxy) => proxy.engineType), [
      'ikev2',
      'sstp',
      'tailscale',
      'easytier',
    ]);
    expect(provider.hasProbeTargets, isFalse);

    provider.setCoreVersion('Corduit v0.4.8');
    expect(provider.hasProbeTargets, isTrue);
    final batch = provider.testAllLatencies();
    await flush();
    expect(engine.measures.keys, ['ike', 'secure', 'control', 'mesh']);
    for (final entry in engine.measures.entries.toList()) {
      entry.value.complete(entry.key.length + 10);
    }
    await batch;
    expect(provider.latencyResults.values.map((result) => result.latencyMs), [
      13,
      16,
      17,
      14,
    ]);
  });
  test(
    'relay measurements use the ordered group without testing individual hops',
    () async {
      provider.loadFromYaml(
        config().replaceFirst('type: select', 'type: relay'),
      );
      await flush();
      engine.isReady = true;
      provider.selectGroup('route');
      expect(provider.canSelectGroup('route'), isFalse);
      final batch = provider.testAllLatencies();
      final single = provider.testLatency('node1');
      await flush();
      expect(engine.measures.keys, ['route']);
      engine.measures['route']!.complete(42);
      await Future.wait([batch, single]);
      expect(provider.getLatency('route')?.latencyMs, 42);
      expect(provider.getLatency('node1'), isNull);
    },
  );
  test(
    'unchanged selection sync does not invalidate the exit IP cache',
    () async {
      await flush();
      engine.isReady = true;
      await provider.syncSelectionsToRust();
      final revision = ProxySelectionEvents.revision;
      await provider.syncSelectionsToRust();
      await provider.selectProxyInGroup(
        'route',
        provider.getSelectedProxyForGroup('route')!,
      );
      expect(ProxySelectionEvents.revision, revision);
      expect(provider.config!.rules, isEmpty);
      expect(provider.config!.dns, isEmpty);
    },
  );
  test(
    'rapid selections serialize and publish only confirmed members',
    () async {
      await flush();
      engine.isReady = true;
      final gate = engine.selectGate = Completer<bool>();
      final first = provider.selectProxyInGroup('route', 'node1');
      final second = provider.selectProxyInGroup('route', 'node2');
      await flush();
      expect(engine.calls, ['node1']);
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
      expect(provider.isSelecting('route'), isTrue);
      gate.complete(true);
      await Future.wait([first, second]);
      expect(engine.calls, ['node1', 'node2']);
      expect(provider.getSelectedProxyForGroup('route'), 'node2');
      expect(engine.selections['route'], 'node2');
      expect(provider.isSelecting('route'), isFalse);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'selected_proxy_route',
        ),
        'node2',
      );
    },
  );
  test(
    'a refused selection preserves the last member and reports failure',
    () async {
      await flush();
      engine
        ..isReady = true
        ..reject = true;
      engine.selections['route'] = 'node0';
      await provider.selectProxyInGroup('route', 'node1');
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
      expect(provider.error, isNotNull);
      expect(provider.isSelecting('route'), isFalse);
    },
  );
  test(
    'a failed post-write read restores and verifies the core baseline',
    () async {
      await flush();
      engine.isReady = true;
      engine.selections['route'] = 'node2';
      var reads = 0;
      engine.onSelected = (group) async {
        if (++reads == 2) throw StateError('read interrupted');
        return engine.selections[group];
      };
      await provider.selectProxyInGroup('route', 'node1');
      expect(engine.calls, ['node1', 'node2']);
      expect(reads, 3);
      expect(provider.getSelectedProxyForGroup('route'), 'node2');
      expect(engine.selections['route'], 'node2');
      expect(provider.error, contains('Previous selection restored'));
    },
  );

  test(
    'failed rollback publishes the observed member and invalidates IP',
    () async {
      await flush();
      engine.isReady = true;
      engine.selections['route'] = 'node0';
      engine.onSelect = (group, proxy) async {
        if (proxy == 'node1') engine.selections[group] = proxy;
        return false;
      };
      final revision = ProxySelectionEvents.revision;
      await provider.selectProxyInGroup('route', 'node1');
      expect(engine.calls, ['node1', 'node0']);
      expect(provider.getSelectedProxyForGroup('route'), 'node1');
      expect(provider.error, contains('could not be restored'));
      expect(ProxySelectionEvents.revision, greaterThan(revision));
      expect(
        (await SharedPreferences.getInstance()).getString(
          'selected_proxy_route',
        ),
        'node1',
      );
    },
  );

  test(
    'unreadable recovery clears both checkmark and stale preference',
    () async {
      await provider.selectProxyInGroup('route', 'node0');
      engine.isReady = true;
      engine.selections['route'] = 'node0';
      var reads = 0;
      engine.onSelected = (group) async {
        if (++reads > 1) throw StateError('bridge unavailable');
        return engine.selections[group];
      };
      await provider.selectProxyInGroup('route', 'node1');
      expect(engine.calls, ['node1', 'node0']);
      expect(provider.getSelectedProxyForGroup('route'), isNull);
      expect(provider.error, contains('Core selection is unknown'));
      expect(
        (await SharedPreferences.getInstance()).getString(
          'selected_proxy_route',
        ),
        isNull,
      );
    },
  );

  test('startup sync uses the same verified recovery path', () async {
    await provider.selectProxyInGroup('route', 'node1');
    engine.isReady = true;
    engine.selections['route'] = 'node0';
    var reads = 0;
    engine.onSelected = (group) async {
      if (++reads == 2) throw StateError('read interrupted');
      return engine.selections[group];
    };
    await provider.syncSelectionsToRust();
    expect(engine.calls, ['node1', 'node0', 'node0']);
    expect(engine.selections['GLOBAL'], 'node0');
    expect(provider.getSelectedProxyForGroup('route'), 'node0');
    expect(provider.error, contains('Previous selection restored'));
  });

  test(
    'storage failure cannot hide a confirmed switch or escape unawaited work',
    () async {
      provider.dispose();
      provider = ProxiesProvider(
        engine: engine,
        preferences: () => Future.error(StateError('storage unavailable')),
      )..loadFromYaml(config());
      await flush();
      engine.isReady = true;
      final revision = ProxySelectionEvents.revision;
      await provider.selectProxyInGroup('route', 'node1');
      expect(provider.getSelectedProxyForGroup('route'), 'node1');
      expect(provider.error, contains('Could not save proxy preferences'));
      expect(ProxySelectionEvents.revision, greaterThan(revision));
      // This entry point deliberately does not return a Future to the widget.
      provider.loadFromYaml(
        '${config()}\n  - {name: alternate, type: select, proxies: [node0]}',
      );
      provider.selectGroup('alternate');
      await flush();
      expect(provider.error, isNotNull);
    },
  );

  test(
    'profile replacement prevents a stale rollback from reaching the core',
    () async {
      await flush();
      engine.isReady = true;
      engine.selections['route'] = 'node0';
      final gate = engine.selectGate = Completer<bool>();
      final operation = provider.selectProxyInGroup('route', 'node2');
      await flush();
      engine.isReady = false;
      provider.loadFromYaml(config(1));
      gate.complete(false);
      await operation;
      expect(engine.calls, ['node2']);
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
    },
  );

  test('an unreadable baseline prevents a core mutation', () async {
    await flush();
    engine.isReady = true;
    engine.onSelected = (_) => Future.error(StateError('read unavailable'));
    await provider.selectProxyInGroup('route', 'node1');
    expect(engine.calls, isEmpty);
    expect(provider.getSelectedProxyForGroup('route'), isNull);
    expect(provider.error, contains('read unavailable'));
  });

  test(
    'a command throwing after mutation still restores the observed baseline',
    () async {
      await flush();
      engine.isReady = true;
      engine.selections['route'] = 'node0';
      engine.onSelect = (group, proxy) async {
        engine.selections[group] = proxy;
        if (proxy == 'node1') throw StateError('reply lost');
        return true;
      };
      await provider.selectProxyInGroup('route', 'node1');
      expect(engine.calls, ['node1', 'node0']);
      expect(engine.selections['route'], 'node0');
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
      expect(provider.error, contains('Previous selection restored'));
    },
  );

  test('new profiles discard obsolete group and node selections', () async {
    await provider.selectProxyInGroup('route', 'node2');
    provider.loadFromYaml(config(1));
    expect(provider.getSelectedProxyForGroup('route'), 'node0');
    await provider.selectProxyInGroup('route', 'missing');
    expect(provider.getSelectedProxyForGroup('route'), 'node0');
    expect(
      () => provider.selectedProxies['route'] = 'missing',
      throwsUnsupportedError,
    );
  });
  test(
    'only a complete batch recommends a node and ties keep profile order',
    () async {
      await flush();
      engine.isReady = true;
      final batch = provider.testAllLatencies();
      await flush();
      engine.measures['node2']!.complete(14);
      engine.measures['node1']!.complete(14);
      await flush();
      expect(provider.lowestLatency, isNull);
      engine.measures['node0']!.completeError(StateError('unavailable'));
      await batch;
      expect(provider.lowestLatency?.proxyName, 'node1');
      expect(engine.calls, isEmpty);
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
      provider.clearLatencies();
      expect(provider.lowestLatency, isNull);
    },
  );
  test('a batch under memory pressure visits every proxy serially', () async {
    final cache = ImageCache();
    addTearDown(() => AppMemoryPolicy.configure(cache));
    AppMemoryPolicy.sample(cache, null, pressure: true);
    await flush();
    engine.isReady = true;
    final batch = provider.testAllLatencies();
    for (var i = 0; i < 3; i++) {
      await flush();
      expect(engine.active, 1);
      engine.measures['node$i']!.complete(30 - i);
    }
    await batch;
    expect(engine.peak, 1);
    expect(provider.lowestLatency?.proxyName, 'node2');
    expect(engine.calls, isEmpty);
  });

  test('changing group stops queued probes and discards old results', () async {
    provider.loadFromYaml(
      '${config(16)}  - {name: next, type: select, proxies: [node7]}\n',
    );
    await flush();
    engine.isReady = true;
    final batch = provider.testAllLatencies();
    await flush();
    provider.selectGroup('next');
    for (final probe in engine.measures.values) {
      probe.complete(12);
    }
    await batch;
    expect(engine.measures, hasLength(4));
    expect(provider.lowestLatency, isNull);
    expect(provider.latencyResults, isEmpty);
  });
  test('batch and individual probes share a four-connection budget', () async {
    provider.loadFromYaml(config(16));
    await flush();
    engine.isReady = true;
    final batch = provider.testAllLatencies();
    final individual = provider.testLatency('node15');
    await flush();
    expect(engine.active, 4);
    while (provider.isTesting || engine.active > 0) {
      for (final probe in engine.measures.values.toList()) {
        if (!probe.isCompleted) probe.complete(23);
      }
      await flush();
    }
    await Future.wait([batch, individual]);
    expect(engine.peak, 4);
    expect(provider.latencyResults.length, 16);
    expect(provider.latencyResults.values.every((r) => r.isSuccess), isTrue);
  });

  test(
    'a preselected profile prepares once for single and group probes',
    () async {
      final ready = Completer<void>();
      var prepares = 0;
      provider.dispose();
      provider =
          ProxiesProvider(
            engine: engine,
            prepareEngine: (_) async {
              prepares++;
              await ready.future;
              engine.becomeReady();
            },
          )..loadFromYaml('''
proxies:
  - {name: node0, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: route, type: select, proxies: [nested], url: 'https://probe.example/test?a=1&a=2', timeout: 1200}
  - {name: nested, type: select, proxies: [node0]}
''');
      expect(provider.canRequestLatency, isTrue);
      expect(provider.canTestLatency, isFalse);
      final single = provider.testLatency('nested');
      final batch = provider.testAllLatencies();
      await flush();
      expect(prepares, 1);
      expect(engine.measures, isEmpty);
      ready.complete();
      await flush();
      expect(engine.probeUrls, {
        'nested': 'https://probe.example/test?a=1&a=2',
      });
      expect(engine.probeTimeouts, {'nested': 1200});
      expect(engine.peak, 1);
      engine.measures['nested']!.complete(37);
      await Future.wait([single, batch]);
      expect(provider.getLatency('nested')?.latencyMs, 37);
    },
  );
  test('cleared results cannot be repopulated by an older probe', () async {
    await flush();
    engine.isReady = true;
    final task = provider.testLatency('node1');
    await flush();
    provider.clearLatencies();
    engine.measures['node1']!.complete(10);
    await task;
    expect(provider.latencyResults, isEmpty);
  });
  test('probe failure remains failure without TCP fallback', () async {
    await flush();
    engine.isReady = true;
    final task = provider.testLatency('node1');
    await flush();
    engine.measures['node1']!.completeError(
      StateError('authentication failed'),
    );
    await task;
    expect(provider.getLatency('node1')!.isSuccess, isFalse);
    expect(provider.getLatency('node1')!.latencyMs, isNull);
    expect(provider.getLatency('node1')!.error, 'authentication');
    expect(engine.measures.length, 1);
  });
  test('only a safe category or HTTP status survives a failed probe', () {
    for (final entry in {
      'Probe TLS handshake failed: no trusted root found': 'certificate',
      'TLS handshake failed': 'tls',
      'DNS lookup failed': 'dns',
      'Probe returned HTTP 503': 'HTTP 503',
      'Probe returned HTTP 5030': 'connection',
      'Network is unreachable': 'unreachable',
      'Connection refused': 'refused',
      'Probe TLS deadline exceeded': 'timeout',
      'Unexpected response': 'connection',
    }.entries) {
      final error = StateError(
        '${entry.key} on https://user:secret@example.invalid/?token=private',
      );
      expect(LatencyResult.failure(error), entry.value);
    }
  });
  test(
    'reloading while a selection awaits does not restore stale UI',
    () async {
      await flush();
      engine.isReady = true;
      final gate = engine.selectGate = Completer<bool>();
      final task = provider.selectProxyInGroup('route', 'node2');
      await flush();
      engine.isReady = false;
      provider.loadFromYaml(config(1));
      gate.complete(true);
      await task;
      expect(provider.getSelectedProxyForGroup('route'), 'node0');
    },
  );
  test('dispose detaches listeners and ignores late replies', () async {
    final owner = ProxiesProvider(engine: engine)..loadFromYaml(config());
    await flush();
    engine.isReady = true;
    final task = owner.testLatency('node0');
    await flush();
    var notifications = 0;
    owner.addListener(() => notifications++);
    owner.dispose();
    engine.measures['node0']!.complete(12);
    await task;
    expect(notifications, 0);
    provider.dispose();
    expect(engine.hasSubscribers, isFalse);
    provider = ProxiesProvider(engine: engine);
  });
}
