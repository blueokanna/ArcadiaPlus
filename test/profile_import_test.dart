import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/profile_document.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/profile_webdav.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Direct extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const link = 'ss://YWVzLTI1Ni1nY206cGFzcw@example.org:443#%E8%8A%82%E7%82%B9';
  const yaml = 'rules: ["MATCH,REJECT"]\n';
  const vision =
      'vless://186d9288-78d7-48a7-9415-49aca63c5cc6@private.example:443?security=tls&flow=xtls-rprx-vision';

  test('preflight checks each VLESS variant once without subscription secrets', () {
    final packetAddr = vision.replaceFirst(
      'flow=xtls-rprx-vision',
      'packetEncoding=packetaddr',
    );
    final result = SubscriptionContent.prepareForImport(
      '$vision&packetEncoding=xudp#private-1\n$vision&packet-encoding=xudp#private-2\n$packetAddr\n$vision-udp443',
    );
    final nodes = jsonDecode(result.content)['proxies'] as List;
    expect(nodes.first['flow'], 'xtls-rprx-vision');
    expect(nodes.first['packet-encoding'], 'xudp');
    expect(nodes[2]['packet-encoding'], 'packetaddr');
    expect(nodes.last['flow'], 'xtls-rprx-vision-udp443');
    final check = result.transportCheck!;
    expect(check, isNot(contains('private')));
    expect(check, isNot(contains('186d9288')));
    expect(result.routeCheck, isNull);
    final probes = (jsonDecode(check)['outbounds'] as List).where(
      (node) => node['outbound_type'] == 'vless',
    );
    expect(probes, hasLength(3));
    for (final invalid in [
      '$vision&type=ws',
      '$vision&type=grpc&serviceName=api',
      '$vision&packetEncoding=none',
      '$vision&packetEncoding=packetaddr',
      '$vision&packetEncoding=xudp&packet-encoding=xudp',
      '$vision&packetEncoding=unknown',
      '$vision-unknown',
      'trojan://pass@edge.example:443?flow=xtls-rprx-vision',
    ]) {
      expect(() => SubscriptionContent.prepare(invalid), throwsFormatException);
    }
  });

  test('subscriptions cannot select local key files or tailnet state', () {
    for (final options in [
      'type: ike, auth: cert, client-cert: local.pem, client-key: key.pem, ca-cert: ca.pem',
      'type: sstp, auth: pap, username: user, password: pass, server-ca: private.pem',
      'type: ts, auth-key: secret, stateFile: identity.json',
    ]) {
      final profile =
          "proxies: [{name: node, server: test.example, port: 443, $options}]\nrules: ['MATCH,node']";
      expect(() => SubscriptionContent.prepare(profile), throwsFormatException);
    }
  });

  test('invalid transport combinations are rejected before native validation', () {
    for (final options in [
      'type: anytls, password: secret, udp: false, udp-over-tcp: true',
      'type: anytls, password: secret, min-idle-session: 33',
      'type: gost-relay, password: secret',
      'type: gost, sni: test.example, tls: false',
      'type: ssh, username: user, password: secret, host-key: accept-any',
      'type: mieru, username: user, password: secret, protocol: udp',
      'type: shadowquic, username: user, password: secret, sni: 127.0.0.1',
      'type: openvpn, username: user, password: secret, skip-cert-verify: true',
      'type: tuic, version: 5, token: secret',
      'type: tuic, version: 4, token: secret, password: extra',
    ]) {
      expect(
        () => SubscriptionContent.prepare(
          'proxies: [{name: n, server: test.example, port: 443, $options}]\nrules: ["MATCH,n"]',
        ),
        throwsFormatException,
      );
    }
  });

  test('preflight tests nested predicates without private profile data', () {
    final result = SubscriptionContent.prepareForImport('''
proxies:
  - {name: private-name, type: socks5, server: private.example, port: 1080, username: user, password: private-credential}
rules: ['NOT,((PROCESS-NAME-REGEX,^editor[0-9]{1,2})),private-name', 'MATCH,REJECT']
''');
    expect(result.content, contains('private-credential'));
    expect(result.routeCheck, isNot(contains('private')));
    final rules = jsonDecode(result.routeCheck!)['rules'] as List;
    expect(rules.first['rule_type'], 'process_name_regex');
    expect(rules.first['outbound'], 'REJECT');
    expect(SubscriptionContent.prepareForImport(link).routeCheck, isNull);
  });

  test('a small YAML document cannot expand aliases without a bound', () {
    final source = StringBuffer(yaml)..writeln('leaf: &leaf ${'a' * 1024}');
    var previous = 'leaf';
    for (var i = 0; i < 6; i++) {
      final name = 'level$i';
      final references = List.filled(8, '*$previous').join(', ');
      source.writeln('$name: &$name [$references]');
      previous = name;
    }
    expect(
      () => SubscriptionContent.prepare(source.toString()),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Expanded profile text'),
        ),
      ),
    );
  });

  test(
    'WebDAV rejects local credentials before filtering or sending a document',
    () async {
      const document = '''
proxies:
  - {name: allowed, type: socks5, server: test.example, port: 1080}
  - {name: blocked, type: openvpn, server: test.example, port: 443, client-key: private.pem}
rules: ['MATCH,allowed']
''';
      var requests = 0;
      final dav = ProfileWebDav(
        'https://dav.example/doc',
        clientFactory: () => MockClient((req) async {
          requests++;
          expect(req.method, 'GET');
          return http.Response(document, 200, headers: {'etag': '"rev"'});
        }),
      );
      await expectLater(dav.store(document), throwsFormatException);
      expect(requests, 0);
      await expectLater(dav.fetch(), throwsFormatException);
      expect(requests, 1);
      expect(dav.canReplace, isFalse);
    },
  );

  test('WebDAV reads only HTTPS files and guards every write', () async {
    const url = 'https://dav.example/dav/profile.yaml';
    for (final address in [
      'http://dav.example/p',
      'https://user:pass@host/p',
      '$url#secret',
      'https://host/dir/',
      '$url\n$link',
    ]) {
      expect(() => ProfileWebDav(address), throwsFormatException);
    }
    var requests = 0;
    final client = ProfileWebDav(
      url,
      username: 'name',
      secret: 'pass',
      clientFactory: () => MockClient((request) async {
        expect(request.url.toString(), url);
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], 'Basic bmFtZTpwYXNz');
        switch (++requests) {
          case 1:
            expect(request.method, 'PUT');
            expect(request.body, yaml);
            expect(request.headers['if-none-match'], '*');
            return http.Response('', 201);
          case 2:
            expect(request.method, 'GET');
            return http.Response(yaml, 200, headers: {'etag': '"rev"'});
          case 3:
            expect(request.headers['if-match'], '"rev"');
            return http.Response('', 412);
          case 4:
            return http.Response(yaml, 200, headers: {'etag': 'W/"rev"'});
          default:
            return http.Response(
              '',
              302,
              headers: {'location': 'https://other.example/'},
            );
        }
      }),
    );
    await client.store(yaml);
    expect(await client.fetch(), yaml);
    expect(client.canReplace, isTrue);
    await expectLater(
      client.store(yaml, replace: true),
      throwsA(isA<SubscriptionStatus>().having((s) => s.status, 'status', 412)),
    );
    expect(client.canReplace, isFalse);
    await client.fetch();
    await expectLater(client.store(yaml, replace: true), throwsStateError);
    await expectLater(
      client.fetch(),
      throwsA(isA<SubscriptionStatus>().having((s) => s.status, 'status', 302)),
    );
    expect(requests, 5);
  });

  test(
    'a concurrent WebDAV refresh cannot authorize a different revision',
    () async {
      var reads = 0;
      final dav = ProfileWebDav(
        'https://dav.example/profile.yaml',
        clientFactory: () => MockClient((request) async {
          expect(request.method, 'GET');
          return http.Response(yaml, 200, headers: {'etag': '"${++reads}"'});
        }),
      );
      await dav.fetch();
      final refreshing = dav.fetch();
      final replacing = expectLater(
        dav.store(yaml, replace: true),
        throwsStateError,
      );
      await refreshing;
      await replacing;
      expect(reads, 2);
      expect(dav.canReplace, isTrue);
    },
  );

  test('a policy is picked as bytes separately from UTF-8 documents', () async {
    final bytes = Uint8List.fromList([0, 97, 115, 109, 255]);
    messenger.setMockMethodCallHandler(ProfileDocument.channel, (call) async {
      expect(call.method, 'pickModule');
      return ['policy.wasm', bytes];
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ProfileDocument.channel, null),
    );
    expect(await ProfileDocument.pickModule(harmony: true), bytes);
  });

  test(
    'OHOS picker handles temporary grants, cancellation and bad bytes',
    () async {
      Object? reply;
      messenger.setMockMethodCallHandler(ProfileDocument.channel, (call) async {
        expect(call.method, 'pick');
        return reply;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(ProfileDocument.channel, null),
      );
      expect(await ProfileDocument.pick(harmony: true), isNull);
      reply = ['我的.YAML', utf8.encode('\ufeff$yaml')];
      final file = await ProfileDocument.pick(harmony: true);
      expect(file?.name, '我的');
      expect(file?.content, yaml);
      expect(file?.source, 'file');
      reply = [
        'bad.txt',
        Uint8List.fromList([255]),
      ];
      await expectLater(
        ProfileDocument.pick(harmony: true),
        throwsFormatException,
      );
    },
  );

  test('mixed node lists retain credentials, labels and routing', () {
    final vmess = base64Encode(
      utf8.encode(
        jsonEncode({
          'add': 'example.org',
          'port': '443',
          'id': '186d9288-78d7-48a7-9415-49aca63c5cc6',
          'net': 'ws',
          'path': '/ws',
          'tls': 'tls',
          'ps': 'demo',
        }),
      ),
    );
    final text =
        '$link\n$link\nvmess://$vmess\nsocks5://user:p%40ss@[::1]:1080#local';
    final encoded = base64Url.encode(utf8.encode(text)).replaceAll('=', '');
    final result = jsonDecode(SubscriptionContent.prepare(encoded));
    expect(result['proxies'][0]['name'], '节点');
    expect(result['proxies'][0]['password'], 'pass');
    expect(result['proxies'][2]['ws-opts']['path'], '/ws');
    expect(result['proxies'][3]['password'], 'p@ss');
    expect(result['proxy-groups'][0]['proxies'], [
      '节点',
      '节点 (2)',
      'demo',
      'local',
    ]);
    expect(result['rules'], ['MATCH,Proxy']);
    expect(SubscriptionContent.prepare(yaml), yaml);
    expect(
      () => SubscriptionContent.prepare('$link\nunknown://host:1'),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.prepare(
        'vless://id@host:443?security=tls&flow=xtls-rprx-vision',
      ),
      throwsFormatException,
    );
  });

  test('rejects unusable nodes without dropping them from a mixed list', () {
    const id = '186d9288-78d7-48a7-9415-49aca63c5cc6';
    for (final invalid in [
      'ss://unknown:secret@example.org:80',
      'vless://bad-id@example.org:443?security=tls',
      'vless://$id@example.org:443?security=reality&pbk=short',
      'trojan://p@example.org:443?type=ws&alpn=h2',
      'trojan://p@example.org:443?sni=first&sni=other',
      'ss://aes-128-gcm:pass@example.org:0',
      'socks5://user:${'a' * 256}@example.org:1080',
      'vmess://W10',
    ]) {
      expect(
        () => SubscriptionContent.prepare('$link\n$invalid'),
        throwsFormatException,
      );
    }
    final profile = jsonDecode(
      SubscriptionContent.prepare(
        '# region\n$link\nvless://$id@example.org:443?security=tls&type=grpc&serviceName=sync&alpn=h2\ntrojan://pass@example.org:443\nhy2://pass@example.org:443?sni=example.org',
      ),
    );
    expect(profile['proxies'], hasLength(4));
  });

  test('URL, redirects, refresh rollback and local nodes share the same import path', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-import-');
    addTearDown(() => dir.delete(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.instance;
    await storage.init();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var body = base64Encode(utf8.encode(link));
    var invalidEncoding = false;
    var status = 200;
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.headers.value('user-agent'), contains('Clash'));
      if (request.uri.path == '/redirect') {
        request.response.statusCode = 302;
        request.response.headers.set('location', '/sub');
      } else if (request.uri.path == '/denied') {
        request.response.statusCode = 403;
      } else {
        request.response.statusCode = status;
        request.response.add(
          invalidEncoding ? [0xff, 0x80] : utf8.encode(body),
        );
      }
      await request.response.close();
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      final provider = ProfilesProvider();
      addTearDown(provider.dispose);
      final older = ProfilesProvider(validateConfig: (_) async => false);
      addTearDown(older.dispose);
      expect(
        await older.addProfileFromFile(
          'regex',
          'file',
          'rules: ["PROCESS-PATH-REGEX,^editor,REJECT"]',
        ),
        isFalse,
      );
      expect(older.importIssue, ImportIssue.routing);
      expect(older.profiles, isEmpty);
      expect(await older.addProfileFromUrl('unsupported', vision), isFalse);
      expect(older.importIssue, ImportIssue.engine);
      expect(older.profiles, isEmpty);
      final root = 'http://127.0.0.1:${server.port}';
      for (final address in [
        '$root/sub\n$link',
        'http://127.0.0.1:65536/sub',
      ]) {
        expect(await provider.addProfileFromUrl('unsafe', address), isFalse);
        expect(provider.importIssue, ImportIssue.address);
      }
      expect(requests, 0);
      expect(
        await provider.addProfileFromUrl('sub', ' $root/redirect '),
        isTrue,
        reason: provider.error,
      );
      final id = provider.profiles.single.id;
      final original = await storage.getProfileConfig(id);
      expect(original, contains('节点'));
      body = '<html>private-token</html>';
      expect(await provider.updateProfile(id), isFalse);
      expect(provider.importIssue, ImportIssue.profile);
      expect(provider.error, isNot(contains('private-token')));
      status = 429;
      final before = requests;
      expect(
        await Future.wait([
          provider.updateProfile(id),
          provider.updateProfile(id),
        ]),
        [false, false],
      );
      expect(requests, before + 2); // one redirect and one HTTP 429
      expect(provider.importIssue, ImportIssue.network);
      expect(provider.importStatus, 429);
      status = 200;
      invalidEncoding = true;
      expect(await provider.updateProfile(id), isFalse);
      expect(provider.importIssue, ImportIssue.encoding);
      expect(provider.importStatus, isNull);
      invalidEncoding = false;
      body = 'rules: ["PROCESS-PATH-REGEX,^editor,REJECT"]';
      await older.loadProfiles();
      expect(await older.updateProfile(id), isFalse);
      expect(older.importIssue, ImportIssue.routing);
      expect(await storage.getProfileConfig(id), original);
      body = vision;
      expect(await older.updateProfile(id), isFalse);
      expect(older.importIssue, ImportIssue.engine);
      expect(await storage.getProfileConfig(id), original);
      body = 'proxies: [{name: n, type: ts, auth-key: secret, state-file: identity.json}]\nrules: ["MATCH,n"]';
      expect(await provider.updateProfile(id), isFalse);
      expect(provider.importIssue, ImportIssue.profile);
      expect(await storage.getProfileConfig(id), original);
      expect(
        await provider.addProfileFromUrl('denied', '$root/denied?token=secret'),
        isFalse,
      );
      expect(provider.importStatus, 403);
      expect(provider.error, isNot(contains('secret')));
      expect(await provider.addProfileFromUrl('local', link), isTrue);
      expect(provider.profiles.last.source, 'link');
    }, _Direct());
  });
}
