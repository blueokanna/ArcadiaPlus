import 'dart:async';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Loopback extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final failed in [false, true]) {
    test(
      'manual refresh follows a ${failed ? 'failed' : 'successful'} scheduled list refresh after restart',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final directory = await Directory.systemTemp.createTemp(
          'arcadia-schedule-',
        );
        addTearDown(() => directory.delete(recursive: true));
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => directory.path,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        SharedPreferences.setMockInitialValues({});
        final storage = StorageService.instance;
        await storage.init();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final base = 'http://127.0.0.1:${server.port}';
        String source(int generation) =>
            '''# generation $generation
proxy-providers:
  a: {type: http, url: $base/a, interval: 120}
  b: {type: http, url: $base/b, interval: 3600}
proxy-groups: [{name: Pool, type: select, use: [a,b]}]
rules: ['MATCH,Pool']
''';
        final started = Completer<void>();
        final release = Completer<void>();
        final requests = <String>[];
        var generation = 1;
        server.listen((request) async {
          final path = request.uri.pathSegments.single;
          requests.add(path);
          if (generation == 2 && path == 'a') {
            started.complete();
            await release.future;
            if (failed) request.response.statusCode = HttpStatus.badGateway;
          }
          if (path == 'profile') {
            if (generation == 2) generation = 3;
            request.response.write(source(generation));
          } else {
            request.response.write(
              'proxies: [{name: $path$generation, type: socks5, server: edge.example, port: 1080}]',
            );
          }
          await request.response.close();
        });
        final initial = ProfilesProvider();
        await initial.loadProfiles();
        expect(
          await initial.addProfileFromUrl('Example', '$base/profile'),
          isTrue,
          reason: initial.error,
        );
        final profile = initial.profiles.single;
        initial.dispose();
        expect(requests, ['profile', 'a', 'b']);
        final nextB = profile.providerRefreshAt.last;
        await storage.updateProfile(
          profile.copyWith(providerRefreshAt: [1, nextB]),
        );
        generation = 2;
        requests.clear();
        final revisions = <ProfileConfig>[];
        final members = <List<String>>[];
        final restarted = ProfilesProvider(
          onPrepared: (_, _, _, changed, text) async {
            if (!changed) return;
            revisions.add((await storage.getProfiles()).single);
            members.add(
              ConfigConverter.parseProxyConfig(text).proxyGroups
                  .singleWhere((g) => g.name == 'Pool')
                  .proxies,
            );
          },
        );
        addTearDown(restarted.dispose);
        await started.future.timeout(const Duration(seconds: 10));
        expect(requests, ['a']);
        final manual = restarted.updateProfile(profile.id);
        final duplicate = restarted.updateProfile(profile.id);
        release.complete();
        expect(await manual, isTrue, reason: restarted.error);
        expect(await duplicate, isTrue);
        expect(requests, ['a', 'profile', 'a', 'b']);
        if (!failed) {
          expect(revisions.first.lastUpdated, profile.lastUpdated);
          expect(revisions.first.providerRefreshAt.last, nextB);
          expect(revisions.first.providerRefreshAt.first, greaterThan(1));
        }
        expect(members, [
          if (!failed) ['a2', 'b1'],
          ['a3', 'b3'],
        ]);
        expect(await storage.getProfileConfig(profile.id), source(3));
        expect(revisions.last.providerRevision, failed ? 2 : 3);
        expect(
          directory
              .listSync(recursive: true)
              .where((file) => file.path.endsWith('.nodes')),
          hasLength(1),
        );
      }, _Loopback()),
    );
  }
}
