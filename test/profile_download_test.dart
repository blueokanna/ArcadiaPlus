import 'dart:async';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends http.BaseClient {
  _Client(this.response);
  final Future<http.StreamedResponse> Function() response;
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => response();
  @override
  void close() => closed = true;
}

class _LoopbackHttpOverrides extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.parse('https://example.invalid/subscription');

  test('startup updates enabled subscriptions and retains invalid or disabled profiles', () async {
    final directory = await Directory.systemTemp.createTemp(
      'arcadia-subscriptions-',
    );
    addTearDown(() => directory.delete(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));

    const old = 'rules: ["MATCH,DIRECT"]\n';
    const updated =
        'rules: ["DOMAIN,changed.example,DIRECT", "MATCH,DIRECT"]\n';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((request) async {
      requests.add(request.uri.path);
      request.response.write(
        request.uri.path == '/enabled' ? updated : 'message: expired',
      );
      await request.response.close();
    });

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.instance;
    await storage.init();
    for (final id in ['enabled', 'disabled', 'invalid']) {
      await storage.addProfile(
        ProfileConfig(
          id: id,
          name: id,
          type: 'url',
          source: 'http://127.0.0.1:${server.port}/$id',
          lastUpdated: DateTime.now(),
          autoUpdate: id != 'disabled',
        ),
      );
      await storage.saveProfileConfig(id, old);
    }
    final completed = Completer<void>();
    final prepared = <String, bool>{};
    final provider = HttpOverrides.runWithHttpOverrides(
      () => ProfilesProvider(
        onPrepared: (id, _, _, changed) async {
          prepared[id] = changed;
          if (prepared.length == 3) completed.complete();
        },
      ),
      _LoopbackHttpOverrides(),
    );
    addTearDown(provider.dispose);
    await completed.future.timeout(const Duration(seconds: 10));

    expect(requests, ['/enabled', '/invalid']);
    expect(prepared, {'enabled': true, 'disabled': false, 'invalid': false});
    expect(await storage.getProfileConfig('enabled'), updated);
    expect(await storage.getProfileConfig('disabled'), old);
    expect(await storage.getProfileConfig('invalid'), old);
  });
  test('preserves body encoding and subscription metadata', () async {
    final client = _Client(
      () async => http.StreamedResponse(
        Stream.value([0xc3, 0xa9]),
        200,
        headers: {
          'content-type': 'text/plain; charset=utf-8',
          'subscription-userinfo': 'total=10',
        },
      ),
    );
    final response = await ProfileDownload.get(
      uri,
      clientFactory: () => client,
    );
    expect(response.body, 'é');
    expect(response.headers['subscription-userinfo'], 'total=10');
    expect(client.closed, isTrue);
  });
  test('rejects oversized chunked responses and closes the client', () async {
    final client = _Client(
      () async => http.StreamedResponse(
        Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
        200,
      ),
    );
    await expectLater(
      ProfileDownload.get(uri, clientFactory: () => client, byteLimit: 3),
      throwsFormatException,
    );
    expect(client.closed, isTrue);
  });
  test('rejects advertised size before subscribing to the body', () async {
    var listened = false;
    final body = StreamController<List<int>>(onListen: () => listened = true);
    final client = _Client(
      () async => http.StreamedResponse(body.stream, 200, contentLength: 10),
    );
    await expectLater(
      ProfileDownload.get(uri, clientFactory: () => client, byteLimit: 3),
      throwsFormatException,
    );
    expect(listened, isFalse);
    expect(client.closed, isTrue);
    unawaited(body.close());
  });
  test('total deadline closes a stalled request', () async {
    final pending = Completer<http.StreamedResponse>();
    final client = _Client(() => pending.future);
    await expectLater(
      ProfileDownload.get(
        uri,
        clientFactory: () => client,
        deadline: const Duration(milliseconds: 10),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(client.closed, isTrue);
    pending.completeError(http.ClientException('closed'));
  });
  test('does not follow a downgrade from HTTPS to plaintext', () async {
    var requests = 0;
    final client = _Client(() async {
      requests++;
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': 'http://example.invalid/next'},
      );
    });
    await expectLater(
      ProfileDownload.get(uri, clientFactory: () => client),
      throwsFormatException,
    );
    expect(requests, 1);
    expect(client.closed, isTrue);
  });

  test('rejects non-HTTP URLs before creating a client', () async {
    await expectLater(
      ProfileDownload.get(Uri.parse('file:///config')),
      throwsFormatException,
    );
  });
}
