import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/android_probe_dns.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Loopback extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const platform = MethodChannel('com.arcadiaplus/proxy');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final storage = StorageService.instance;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('arcadia-http-dns-');
    addTearDown(() => dir.delete(recursive: true));
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    SharedPreferences.setMockInitialValues({});
    await storage.init();
    await storage.saveDnsSettings(DnsSettings(requireEncryptedDns: true));
  });

  test(
    'no profile keeps the same policy and a missing active file fails closed',
    () async {
      final settings = await storage.getDnsSettings();
      expect(
        ConfigConverter.effectiveDns(null, settings),
        ConfigConverter.effectiveDns('{}', settings),
      );
      await storage.setActiveProfileId('missing');
      final task = await AndroidProbeDns.connectMaintenance(
        Uri.https('localhost', '/'),
        null,
        null,
      );
      await expectLater(task.socket, throwsA(isA<MaintenanceDnsFailure>()));
    },
  );

  test('updates fail closed even for a system-resolvable name', () async {
    final hosts = <String>[];
    messenger.setMockMethodCallHandler(platform, (call) async {
      expect(call.method, 'resolveMaintenanceHost');
      hosts.add(call.arguments['host'] as String);
      return null;
    });
    for (final host in ['api.github.com', 'localhost']) {
      final task = await AndroidProbeDns.connectMaintenance(
        Uri.https(host, '/'),
        null,
        null,
      );
      await expectLater(task.socket, throwsA(isA<MaintenanceDnsFailure>()));
    }
    expect(hosts, ['api.github.com', 'localhost']);
  });

  test('a required country filter cannot silently disappear before core initialization', () async {
    var requests = 0;
    messenger.setMockMethodCallHandler(platform, (call) async {
      requests++;
      return null;
    });
    await storage.setActiveProfileId('country');
    for (final enabled in [true, false]) {
      await storage.saveProfileConfig('country', '''
dns:
  fallback: [https://1.1.1.1/dns-query]
  fallback-filter: {geoip: $enabled}
''');
      final uri = Uri.https('localhost', '/');
      final dashboardTask = await AndroidProbeDns().connect(uri, null, null);
      await expectLater(
        dashboardTask.socket,
        throwsA(
          isA<SocketException>().having(
            (e) => e.message,
            'message',
            enabled
                ? 'DNS country filter unavailable'
                : 'Encrypted DNS unavailable',
          ),
        ),
      );
      final downloadTask = await AndroidProbeDns.connectMaintenance(
        uri,
        null,
        null,
      );
      await expectLater(
        downloadTask.socket,
        throwsA(isA<MaintenanceDnsFailure>()),
      );
      expect(requests, enabled ? 0 : 2);
    }
  });

  test(
    'concurrent probes recover from bad YAML and reread DNS after changes',
    () async {
      await storage.setActiveProfileId('policy');
      final observed = <String, List<String>>{};
      messenger.setMockMethodCallHandler(platform, (call) async {
        final dns = jsonDecode(call.arguments['dns'] as String) as Map;
        observed[call.method] = (dns['nameservers'] as List).cast<String>();
        return null;
      });
      Future<void> request(bool dashboard, Matcher failure) async {
        final uri = Uri.https('dashboard.test', '/');
        final task = await (dashboard
            ? AndroidProbeDns().connect(uri, null, null)
            : AndroidProbeDns.connectMaintenance(uri, null, null));
        await expectLater(task.socket, throwsA(failure));
      }

      await storage.saveProfileConfig('policy', '[]');
      await Future.wait([
        request(true, isA<FormatException>()),
        request(false, isA<MaintenanceDnsFailure>()),
      ]);
      expect(observed, isEmpty);
      for (final ip in ['192.0.2.1', '192.0.2.2']) {
        final server = 'https://$ip/dns-query';
        await storage.saveProfileConfig(
          'policy',
          'dns: {nameserver: [$server]}',
        );
        observed.clear();
        await Future.wait([
          request(true, isA<SocketException>()),
          request(false, isA<MaintenanceDnsFailure>()),
        ]);
        expect(observed, {
          'resolveProbeHost': [server],
          'resolveMaintenanceHost': [server],
        });
      }
      await storage.saveDnsSettings(
        DnsSettings(
          overrideDns: true,
          requireEncryptedDns: true,
          nameservers: ['https://192.0.2.3/dns-query'],
        ),
      );
      await request(false, isA<MaintenanceDnsFailure>());
      expect(observed['resolveMaintenanceHost'], [
        'https://192.0.2.3/dns-query',
      ]);
    },
  );

  test(
    'subscription redirects resolve again with the committed DNS policy',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final hosts = <String>[];
      final upstreams = <String>[];
      messenger.setMockMethodCallHandler(platform, (call) async {
        expect(call.method, 'resolveMaintenanceHost');
        hosts.add(call.arguments['host'] as String);
        final dns = jsonDecode(call.arguments['dns'] as String) as Map;
        upstreams.add((dns['nameservers'] as List).first as String);
        return '127.0.0.1';
      });
      Future<void> changeDns(String ip) => storage.saveDnsSettings(
        DnsSettings(
          overrideDns: true,
          requireEncryptedDns: true,
          nameservers: ['https://$ip/dns-query'],
        ),
      );
      await changeDns('192.0.2.1');
      server.listen((request) async {
        if (request.uri.path == '/sub') {
          await changeDns('192.0.2.2');
          await request.response.redirect(
            Uri.http('rules.test:${server.port}', '/rules'),
          );
        } else {
          request.response.write(request.headers.host);
          await request.response.close();
        }
      });
      final response = await ProfileDownload.get(
        Uri.http('subscription.test:${server.port}', '/sub'),
        clientFactory: () => IOClient(
          HttpClient()
            ..connectionFactory = AndroidProbeDns.connectMaintenance
            ..findProxy = (_) => 'DIRECT',
        ),
      );
      expect(response.body, 'rules.test');
      expect(hosts, ['subscription.test', 'rules.test']);
      expect(upstreams, [
        'https://192.0.2.1/dns-query',
        'https://192.0.2.2/dns-query',
      ]);
    }, _Loopback()),
  );

  test('a literal proxy does not resolve the remote host locally', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final task = await AndroidProbeDns.connectMaintenance(
      Uri.https('remote.invalid', '/'),
      '127.0.0.1',
      server.port,
    );
    final socket = await task.socket;
    addTearDown(socket.destroy);
    (await accepted).destroy();
    expect(socket.address, InternetAddress.loopbackIPv4);
  });

  test(
    'standard subscription DNS uses the system and strict failures stay typed',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) async {
        requests++;
        request.response.write('rules: ["MATCH,DIRECT"]');
        await request.response.close();
      });
      final dnsRequests = <String>[];
      messenger.setMockMethodCallHandler(platform, (call) async {
        dnsRequests.add(call.arguments['host'] as String);
        return null;
      });
      Future<void> download() async {
        await ProfileDownload.get(
          Uri.http('localhost:${server.port}', '/subscription'),
          clientFactory: () => IOClient(
            HttpClient()
              ..connectionFactory = AndroidProbeDns.connectMaintenance,
          ),
        );
      }

      await expectLater(download(), throwsA(isA<MaintenanceDnsFailure>()));
      expect(dnsRequests, ['localhost']);
      expect(requests, 0);
      await storage.saveDnsSettings(DnsSettings());
      await download();
      expect(dnsRequests, ['localhost']);
      expect(requests, 1);
    }, _Loopback()),
  );
}
