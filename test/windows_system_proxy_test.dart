import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/windows_system_proxy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/windows_proxy');
  late Directory directory;
  late File snapshot;
  late WindowsSystemProxy proxy;
  late Map<String, Object> state;
  var failApply = false;
  const original = <String, Object>{
    'flags': 13,
    'server': 'old.example:8080',
    'bypass': '*.internal',
    'autoConfigUrl': 'https://intranet.example/proxy.pac',
  };

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('arcadia-proxy-test');
    snapshot = File('${directory.path}/snapshot.json');
    state = Map.of(original);
    failApply = false;
    proxy = WindowsSystemProxy(
      channel: channel,
      snapshotFile: () async => snapshot,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') return state;
          if (failApply) throw PlatformException(code: 'access_denied');
          state = Map<String, Object>.from(call.arguments as Map);
          return null;
        });
  });

  test(
    'rule downloads respect local proxy ownership and bypass entries',
    () async {
      state = {
        'flags': 3,
        'server': '127.0.0.1:7890',
        'bypass': '<local>;*.internal;skip.example:443',
        'autoConfigUrl': '',
      };
      final resolve = await proxy.ruleProxy();
      final feed = Uri.parse('https://rules.example/table');
      expect(resolve(feed), '127.0.0.1:7890');
      for (final host in [
        'skip.example',
        'host.internal',
        'localhost',
        '127.0.0.1',
        'router',
        'host.local',
      ]) {
        expect(resolve(Uri.https(host, '/')), isNull);
      }
      expect(resolve(Uri.http('rules.example', '/')), isNull);
      await proxy.enable('127.0.0.1:7891', '<local>');
      expect(state['bypass'], '<local>;*.internal;skip.example:443');
      expect((await proxy.ruleProxy())(feed), isNull);
      state = Map.of(original);
      expect((await proxy.ruleProxy())(feed), isNull);
    },
  );

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test(
    'enable, change port and restore PAC/WPAD across a new service instance',
    () async {
      await proxy.enable('127.0.0.1:7890', '<local>;10.*');
      expect(state['flags'], 3);
      expect(state['autoConfigUrl'], isEmpty);
      await proxy.enable('127.0.0.1:7891', '<local>');
      final saved = jsonDecode(await snapshot.readAsString()) as Map;
      expect(saved, containsPair('server', original['server']));
      final restarted = WindowsSystemProxy(
        channel: channel,
        snapshotFile: () async => snapshot,
      );
      await restarted.restoreOwned(7890);
      expect(state, original);
      expect(await snapshot.exists(), isFalse);
    },
  );

  test(
    'automatic cleanup preserves a proxy selected outside ArcadiaPlus',
    () async {
      await proxy.enable('127.0.0.1:7890', '<local>');
      final external = {
        ...original,
        'flags': 3,
        'server': 'corporate.example:8080',
      };
      state = external;
      await proxy.restoreOwned(7890);
      expect(state, external);
      expect(await snapshot.exists(), isFalse);
    },
  );

  test(
    'automatic cleanup without an ownership record leaves WinINET alone',
    () async {
      state = {...original, 'flags': 3, 'server': '127.0.0.1:7890'};
      final external = state;
      await proxy.restoreOwned(7890);
      expect(state, external);
    },
  );

  test('a failed restore retains the recovery snapshot', () async {
    await proxy.enable('127.0.0.1:7890', '<local>');
    failApply = true;
    await expectLater(proxy.disable(), throwsA(isA<PlatformException>()));
    expect(await snapshot.exists(), isTrue);
    expect(WindowsSystemProxy.enabled(state), isTrue);
  });

  test(
    'the dashboard switch only controls an active ArcadiaPlus proxy',
    () async {
      final other = {...original, 'flags': 3, 'server': '127.0.0.1:7891'};
      state = Map.of(other);
      expect(await proxy.isManaged(), isFalse);
      await proxy.disable();
      expect(state, other);
      await proxy.enable('127.0.0.1:7890', '<local>');
      expect(await proxy.isManaged(), isTrue);
      await proxy.disable();
      expect(await proxy.isManaged(), isFalse);
      expect(state, other);
      await proxy.enable('127.0.0.1:7890', '<local>');
      state = Map.of(other);
      expect(await proxy.isManaged(), isFalse);
      await proxy.disable();
      expect(state, other);
    },
  );

  test(
    'a dormant PAC URL does not undo a successfully enabled proxy',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'read') return state;
            state = {
              ...Map<String, Object>.from(call.arguments as Map),
              'autoConfigUrl': original['autoConfigUrl']!,
            };
            return null;
          });
      await proxy.enable('127.0.0.1:7890', '<local>;127.*');
      expect(WindowsSystemProxy.enabled(state), isTrue);
      await proxy.disable();
      expect(state, original);
    },
  );

  test('formatted bypass lists still verify and restore ownership', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') return state;
          state = Map<String, Object>.from(call.arguments as Map);
          if (state['flags'] == 3) {
            state['bypass'] = ' <LOCAL>; 10.*; ';
          }
          return null;
        });
    await proxy.enable('127.0.0.1:7890', '<local>;10.*');
    expect(await proxy.isManaged(), isTrue);
    await proxy.disable();
    expect(state, original);
  });

  test('read-back failure rolls back the successful write', () async {
    var failNextRead = false;
    var writes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') {
            if (failNextRead) {
              failNextRead = false;
              throw PlatformException(code: 'read_failed');
            }
            return state;
          }
          failNextRead = ++writes == 1;
          state = Map<String, Object>.from(call.arguments as Map);
          return null;
        });
    await expectLater(
      proxy.enable('127.0.0.1:7890', '<local>'),
      throwsA(isA<PlatformException>()),
    );
    expect(state, original);
    expect(writes, 2);
  });

  test('failed verification leaves a newer external proxy in place', () async {
    final external = {...original, 'flags': 3, 'server': 'company.test:8080'};
    var writes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') return state;
          state = ++writes == 1
              ? Map.of(external)
              : Map<String, Object>.from(call.arguments as Map);
          return null;
        });
    await expectLater(
      proxy.enable('127.0.0.1:7890', '<local>'),
      throwsA(isA<FileSystemException>()),
    );
    await proxy.restoreOwned(7890);
    expect(state, external);
    expect(writes, 1);
  });

  test(
    'a takeover during snapshot creation cancels the pending write',
    () async {
      final external = {...original, 'flags': 3, 'server': 'company.test:8080'};
      var writes = 0;
      proxy = WindowsSystemProxy(
        channel: channel,
        snapshotFile: () async {
          state = Map.of(external);
          return snapshot;
        },
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'read') return state;
            writes++;
            state = Map<String, Object>.from(call.arguments as Map);
            return null;
          });
      await expectLater(
        proxy.enable('127.0.0.1:7890', '<local>'),
        throwsA(isA<FileSystemException>()),
      );
      expect(state, external);
      expect(writes, 0);
    },
  );

  test('overlapping enable and disable transactions are serialized', () async {
    await Future.wait([
      proxy.enable('127.0.0.1:7890', '<local>'),
      proxy.disable(),
    ]);
    expect(state, original);
  });

  test('ownership checks require an enabled local endpoint', () async {
    state = {...original, 'flags': 3, 'server': 'remote.example:7890'};
    expect(await proxy.targets(7890), isFalse);
    state = {...state, 'server': 'http=127.0.0.1:7890;https=127.0.0.1:7890'};
    expect(await proxy.targets(7890), isTrue);
    state = {...state, 'flags': 1};
    expect(await proxy.targets(7890), isFalse);
  });

  test('a corrupt recovery snapshot prevents changing system state', () async {
    await snapshot.writeAsString('{broken');
    await expectLater(
      proxy.enable('127.0.0.1:7890', '<local>'),
      throwsA(isA<FormatException>()),
    );
    expect(state, original);
    expect(await snapshot.readAsString(), '{broken');
  });

  test('partial native updates are detected and rolled back', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'read') return state;
          final requested = Map<String, Object>.from(call.arguments as Map);
          state = requested['flags'] == 3
              ? {...requested, 'flags': 11} // PAC remained enabled.
              : requested;
          return null;
        });
    await expectLater(
      proxy.enable('127.0.0.1:7890', '<local>'),
      throwsA(isA<FileSystemException>()),
    );
    expect(state, original);
    expect(await snapshot.exists(), isTrue);
  });
}
