import 'dart:io';

import 'package:arcadiaplus/src/services/gnome_system_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late File snapshot;
  late Map<String, String> original;
  late Map<String, String> live;
  late GnomeSystemProxy proxy;
  String? refused;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('arcadia-gnome-');
    snapshot = File('${directory.path}/proxy.json');
    original = {
      'proxy.http host': "'corporate.test'",
      'proxy.http port': '3128',
      'proxy.https host': "''",
      'proxy.https port': '0',
      'proxy.socks host': "''",
      'proxy.socks port': '0',
      'proxy ignore-hosts': "['intranet.test']",
      'proxy mode': "'auto'",
    };
    live = Map.of(original);
    refused = null;
    proxy = GnomeSystemProxy(
      snapshotFile: () async => snapshot,
      run: (arguments) async {
        final key =
            '${arguments[1].replaceFirst('org.gnome.system.', '')} ${arguments[2]}';
        if (arguments[0] == 'get') return ProcessResult(1, 0, live[key], '');
        if (refused == key) return ProcessResult(1, 1, '', 'Denied');
        live[key] = arguments[3];
        return ProcessResult(1, 0, '', '');
      },
    );
  });
  tearDown(() async => directory.delete(recursive: true));

  test(
    'repeated takeover preserves the previous PAC mode and settings',
    () async {
      await proxy.enable('127.0.0.1', 7890, ['10.0.0.0/8']);
      await proxy.enable('::1', 7891, ['172.16.0.0/12']);
      expect(await proxy.enabled(), isTrue);
      expect(live['proxy.http host'], "'::1'");
      await proxy.restore();
      expect(live, original);
      expect(await snapshot.exists(), isFalse);
    },
  );

  test('a rejected apply restores earlier writes', () async {
    refused = 'proxy.socks host';
    await expectLater(
      proxy.enable('127.0.0.1', 7890, []),
      throwsA(isA<ProcessException>()),
    );
    expect(live, original);
    expect(await snapshot.exists(), isFalse);
  });

  test('a partial restore remains retryable', () async {
    await proxy.enable('127.0.0.1', 7890, []);
    refused = 'proxy.socks host';
    await expectLater(proxy.restore(), throwsA(isA<ProcessException>()));
    expect(await snapshot.exists(), isTrue);
    refused = null;
    await proxy.restore();
    expect(live, original);
    expect(await snapshot.exists(), isFalse);
  });

  test(
    'restore leaves an externally modified configuration in place',
    () async {
      await proxy.enable('127.0.0.1', 7890, []);
      live['proxy.http host'] = "'other-client.test'";
      final external = Map.of(live);
      await proxy.restore();
      expect(live, external);
      expect(await snapshot.exists(), isFalse);
    },
  );
}
