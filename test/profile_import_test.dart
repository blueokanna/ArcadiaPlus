import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_document.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/profile_webdav.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:arcadiaplus/src/services/subscription_transports.dart';
import 'package:file_picker/file_picker.dart';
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

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name, this.chunks, {this.size});

  @override
  final String name;
  final Stream<Uint8List> chunks;
  final int? size;

  @override
  Uri get uri => Uri.parse('content://documents/$name');
  @override
  int? lengthSync() => size;
  @override
  Stream<Uint8List> readAsByteStream() => chunks;
  @override
  Future<int?> length() => throw StateError('Unexpected extra file read');
  @override
  Future<Uint8List> readAsBytes() => throw StateError('Unexpected full read');
  @override
  Never get xFile => throw StateError('Unexpected XFile access');
}

class _Picker extends FilePickerPlatform {
  PlatformFile? file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const link = 'ss://YWVzLTI1Ni1nY206cGFzcw@example.org:443#%E8%8A%82%E7%82%B9';
  const yaml = 'rules: ["MATCH,REJECT"]\n';
  const vision =
      'vless://186d9288-78d7-48a7-9415-49aca63c5cc6@private.example:443?security=tls&flow=xtls-rprx-vision';
  const key =
      '09c0c222c6bad1f39d638b25d3c81d69624241e5331101cf59c8baf5f24ee153';
  const reality =
      'vless://186d9288-78d7-48a7-9415-49aca63c5cc6@[2001:db8::7]:443?'
      'type=raw&security=reality&encryption=none&flow=xtls-rprx-vision'
      '&sni=cover.example&fp=chrome&pbk=$key&sid=0012&spx=%2F&allowInsecure=0';

  test('folded Base64 crosses alphabet, escape and UTF-8 boundaries', () {
    for (final extra in ['', 'a', 'ab']) {
      final source = '${'a' * 24575}雪🚀${'模拟' * 9000}$extra';
      final encoded = base64Url.encode(utf8.encode(source));
      final escape = encoded.codeUnitAt(32767).toRadixString(16);
      final folded =
          '${encoded.substring(0, 32767)}%\r\n$escape'
          '${encoded.substring(32768).replaceAll('=', '%3D')}';
      for (final body in [folded, encoded, encoded.replaceAll('=', '')]) {
        expect(SubscriptionContent.unpack(body), source);
      }
    }
    for (final text in [
      'AQ=',
      'A',
      'AQ==Z',
      'AQ%253D%253D',
      '%',
      '%2',
      '%GG',
      '/w==',
    ]) {
      for (final padding in ['', 'YWFh' * 8192]) {
        expect(
          () => SubscriptionContent.unpack('$padding$text'),
          throwsA(
            isA<SubscriptionEncoding>().having(
              (e) => e.source,
              'source',
              isNull,
            ),
          ),
        );
      }
    }
  });

  test('REALITY Vision survives link lists, aliases and private preflight', () {
    final encoded = base64Url
        .encode(utf8.encode('# region\r\n$reality#%E9%9B%AA\r\n$reality#雪'))
        .replaceAll('=', '');
    final result = SubscriptionContent.prepareForImport(
      '${encoded.substring(0, 40)}\n${encoded.substring(40)}',
    );
    final config = ConfigConverter.parseClashConfig(result.content);
    expect(config.proxies.map((p) => p.name), ['雪', '雪 (2)']);
    expect(config.proxyGroups.first.proxies, ['雪', '雪 (2)']);
    expect(config.rules, ['MATCH,Proxy']);
    final options = config.proxies.first.options;
    expect(options['flow'], 'xtls-rprx-vision');
    expect(options['security'], 'reality');
    expect(options['short-id'], '0012');
    expect(options['public-key'], key);
    expect(options['sni'], 'cover.example');
    expect(options['fingerprint'], 'chrome');
    expect(options, isNot(contains('spider-x')));
    expect(jsonDecode(result.content)['proxies'].first['spider-x'], '/');
    final check = result.transportCheck!;
    expect(check, contains('reality'));
    for (final secret in [key, '2001:db8', 'cover.example', '186d9288', '雪']) {
      expect(check, isNot(contains(secret)));
    }
    for (final invalid in [
      '$reality&shortId=11',
      '$reality&pbk=$key',
      '$reality&pqv=required',
      reality.replaceFirst('allowInsecure=0', 'allowInsecure=1&insecure=0'),
      reality.replaceFirst('0012', '012'),
      reality.replaceFirst('raw', 'ws'),
      reality.replaceFirst('reality', 'tls'),
      reality.replaceFirst('%2F', '%0A'),
    ]) {
      expect(
        () => SubscriptionContent.prepare('$link\n$invalid'),
        throwsFormatException,
      );
    }
  });

  test('Clash REALITY IDs retain their YAML spelling and group references', () {
    const source =
        '''
proxies:
  - name: 香港 01
    type: vless
    server: private.example
    port: 443
    uuid: 186d9288-78d7-48a7-9415-49aca63c5cc6
    network: raw
    flow: xtls-rprx-vision
    servername: cover.example
    client-fingerprint: chrome
    reality-opts: {public-key: '$key', short-id: 0012, support-x25519mlkem768: true}
proxy-groups: [{name: 出口, type: select, proxies: [香港 01, DIRECT]}]
rules: ['MATCH,出口']
''';
    final stored = SubscriptionContent.prepare(source);
    expect(stored, source);
    expect(
      SubscriptionContent.prepare(
        source.replaceFirst('mlkem768: true', 'mlkem768: false'),
      ),
      contains('mlkem768: false'),
    );
    final config = ConfigConverter.parseClashConfig(stored);
    expect(config.proxies.single.options['short-id'], '0012');
    expect(
      config.proxies.single.options,
      isNot(contains('support-x25519mlkem768')),
    );
    expect(config.proxyGroups.first.proxies, ['香港 01', 'DIRECT']);
    expect(config.rules, ['MATCH,出口']);
    final edited = ProfileRuleOverrides.compose((
      stored,
      'rules: ["DOMAIN,local.test,DIRECT"]',
    ));
    final withLocalRules = ConfigConverter.parseClashConfig(edited);
    expect(withLocalRules.proxies.single.options['short-id'], '0012');
    expect(withLocalRules.rules, ['DOMAIN,local.test,DIRECT', 'MATCH,出口']);
    for (final invalid in [
      source.replaceFirst('0012', '00xz'),
      source.replaceFirst('mlkem768: true', "mlkem768: 'true'"),
      source.replaceFirst('support-x25519mlkem768', 'require-x25519mlkem768'),
      source.replaceFirst(key, 'invalid'),
      source.replaceFirst('186d9288', 'invalid'),
      source.replaceFirst('cover.example', 'bad..example'),
      source.replaceFirst('network: raw', 'network: raw\n    alpn: [h2, 2]'),
      source.replaceFirst(
        'servername:',
        'sni: conflict.example\n    servername:',
      ),
      source.replaceFirst('network: raw', 'network: ws'),
      source.replaceFirst('[香港 01, DIRECT]', '[香港 01, missing]'),
      source.replaceFirst('[香港 01, DIRECT]', '[香港 01, 出口]'),
      source.replaceFirst('MATCH,出口', 'MATCH,missing'),
    ]) {
      expect(() => SubscriptionContent.prepare(invalid), throwsFormatException);
    }
  });

  test('a large list checks a single REALITY variant and keeps node order', () {
    final lines = List.generate(256, (i) => '$reality#HK%20$i').join('\n');
    final prepared = SubscriptionContent.prepareForImport(
      base64Encode(utf8.encode(lines)),
    );
    final group = jsonDecode(prepared.content)['proxy-groups'].single;
    expect(group['proxies'], List.generate(256, (i) => 'HK $i'));
    final checks = jsonDecode(prepared.transportCheck!)['outbounds'] as List;
    expect(
      checks.where((node) => node['outbound_type'] == 'vless'),
      hasLength(1),
    );
  });

  test('VLESS passes the same key bytes to released and local engines', () {
    const standard = '3+Dh4uPk5ebn6Onq6+zt7u/w8fLz9PX29/j5+vv8/f4=';
    const urlSafe = '3-Dh4uPk5ebn6Onq6-zt7u_w8fLz9PX29_j5-vv8_f4';
    for (final value in [standard, Uri.encodeComponent(standard), urlSafe]) {
      final source = reality
          .replaceFirst('pbk=$key', 'publicKey=$value')
          .replaceFirst('sid=0012', 'shortId=')
          .replaceFirst('spx=', 'spiderX=');
      final stored = SubscriptionContent.prepare(
        '$source&path=%2F&alpn=h2%2Chttp%2F1.1',
      );
      final options = ConfigConverter.parseClashConfig(stored)
          .proxies
          .single
          .options;
      expect(options['public-key'], standard);
      expect(options['short-id'], '');
      expect(options['alpn'], ['h2', 'http/1.1']);
    }
  });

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

  test('ambiguous TLS aliases and plugin overrides fail closed', () {
    const base = 'name: node, server: edge.example, port: 443';
    for (final options in [
      'type: trojan, password: secret, skip-cert-verify: "true"',
      'type: hysteria2, password: secret, skip-cert-verify: 1',
      'type: shadowtls, insecure: "yes"',
      'type: shadowtls, tls-insecure: true',
      'type: ss, plugin: v2ray-plugin, plugin-opts: {tls: true, skip-cert-verify: "1"}',
    ]) {
      final text = 'proxies: [{$base, $options}]\nrules: ["MATCH,node"]';
      expect(() => SubscriptionContent.prepare(text), throwsFormatException);
      expect(
        () => ConfigConverter.convertClashYamlToJson(text),
        throwsFormatException,
      );
    }
    const safe =
        'proxies: [{$base, type: trojan, password: test, skip-cert-verify: false}]\nrules: ["MATCH,node"]';
    expect(SubscriptionContent.prepare(safe), safe);
  });

  test('only an explicitly chosen local document can name a file rule set', () {
    for (final key in ['rule-providers', 'rule_providers']) {
      final text =
          '$key: {ads: {type: FiLe, behavior: domain, path: private.test}}\nrules: ["RULE-SET,ads,REJECT", "MATCH,DIRECT"]';
      expect(() => SubscriptionContent.prepare(text), throwsFormatException);
      expect(
        SubscriptionContent.prepare(text, allowLocalListeners: true),
        text,
      );
      final remote = text.replaceFirst(
        'type: FiLe',
        'type: http, url: https://rules.example/list',
      );
      expect(SubscriptionContent.prepare(remote), remote);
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

  test(
    'WebDAV imports preserve node TLS settings without allowing re-upload',
    () async {
      const source = '''# retained on import
proxies: [{name: edge, type: hy2, server: edge.example, port: 443, password: pass, skip-cert-verify: true}]
rules: ['MATCH,edge']
''';
      var requests = 0;
      final dav = ProfileWebDav(
        'https://dav.example/profile.yaml',
        clientFactory: () => MockClient((request) async {
          requests++;
          expect(request.method, 'GET');
          return http.Response(source, 200, headers: {'etag': '"rev"'});
        }),
      );
      final document = await dav.fetch();
      expect(document, source);
      expect(SubscriptionContent.prepareForImport(document).unverifiedNodes, 1);
      await expectLater(
        dav.store(document, replace: true),
        throwsA(isA<UnverifiedSubscriptionTls>()),
      );
      expect(dav.canReplace, isFalse);
      expect(requests, 1);
    },
  );

  test('WebDAV streams exact UTF-8 bytes at surrogate boundaries', () async {
    final source = '#${'字' * 16382}🌍${'x' * 87000}\r\n$yaml';
    final expected = utf8.encode(source);
    var blocks = 0;
    final client = ProfileWebDav(
      'https://dav.example/stream.yaml',
      clientFactory: () => MockClient.streaming((request, stream) async {
        expect(request.method, 'PUT');
        expect(request.headers['if-none-match'], '*');
        expect(request.contentLength, expected.length);
        var offset = 0;
        await for (final block in stream) {
          expect(block.length, inInclusiveRange(1, 48 << 10));
          expect(block, expected.getRange(offset, offset + block.length));
          offset += block.length;
          blocks++;
        }
        expect(offset, expected.length);
        return http.StreamedResponse(const Stream.empty(), 201);
      }),
    );
    await client.store(source);
    expect(blocks, greaterThan(2));
  });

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
    const unverified = '''
proxies: [{name: edge, type: hy2, server: edge.example, port: 443, password: pass, skip-cert-verify: true}]
rules: ['MATCH,edge']
''';
    await expectLater(
      client.store(unverified),
      throwsA(isA<UnverifiedSubscriptionTls>()),
    );
    expect(requests, 0);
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

  group('streamed local files', () {
    final picker = _Picker();
    setUp(() {
      final previous = FilePickerPlatform.instance;
      addTearDown(() => FilePickerPlatform.instance = previous);
      FilePickerPlatform.instance = picker..file = null;
    });

    test('unknown size, split UTF-8, cancellation and empty files', () async {
      expect(await ProfileDocument.pickRules(harmony: false), isNull);
      picker.file = _PickedFile(
        'profile.yaml',
        Stream.fromIterable([
          Uint8List.fromList([0xe9]),
          Uint8List.fromList([0x9b, 0xaa]),
        ]),
      );
      final file = await ProfileDocument.pick(harmony: false);
      expect(file?.content, '雪');
      expect(file?.name, 'profile');
      expect(file?.source, 'file');
      const jsonc = '// comment\r\n{"outbounds":[{"type":"direct"}]}';
      picker.file = _PickedFile(
        'Office.JSONC',
        Stream.value(utf8.encode(jsonc)),
      );
      final commented = await ProfileDocument.pick(harmony: false);
      expect(commented?.name, 'Office');
      expect(commented?.content, jsonc);
      picker.file = _PickedFile('empty.conf', const Stream.empty());
      await expectLater(
        ProfileDocument.pick(harmony: false),
        throwsFormatException,
      );
    });

    test(
      'rule limits reject a large grant and cancel underreported data',
      () async {
        const max = 2 << 20;
        final tooLarge = throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'limit'),
        );
        picker.file = _PickedFile(
          'rules.txt',
          const Stream.empty(),
          size: max + 1,
        );
        await expectLater(ProfileDocument.pickRules(harmony: false), tooLarge);
        var cancelled = false;
        final body = StreamController<Uint8List>(
          onCancel: () => cancelled = true,
        );
        picker.file = _PickedFile('rules.txt', body.stream, size: 1);
        body.add(Uint8List(max));
        body.add(Uint8List.fromList([0xff]));
        await expectLater(ProfileDocument.pickRules(harmony: false), tooLarge);
        expect(cancelled, isTrue);
        await body.close();
      },
    );

    test(
      'WASM bytes survive chunk boundaries without UTF-8 conversion',
      () async {
        picker.file = _PickedFile(
          'module.wasm',
          Stream.fromIterable([
            Uint8List.fromList([0, 97, 115, 109]),
            Uint8List.fromList([255, 0]),
          ]),
        );
        expect(await ProfileDocument.pickModule(harmony: false), [
          0,
          97,
          115,
          109,
          255,
          0,
        ]);
      },
    );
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
      expect(request.headers.value('user-agent'), contains('Clash.Meta'));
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
      final root = 'http://127.0.0.1:${server.port}';
      final vpn = ProfilesProvider(validateConfig: (_) async => true);
      addTearDown(vpn.dispose);
      await vpn.loadProfiles();
      final originalBody = body;
      body = 'client\nremote test.example 1194 udp\nauth-user-pass\n';
      expect(
        await vpn.addProfileFromUrl(
          'login',
          '$root/sub',
          login: (servers) async {
            expect(servers, ['test.example']);
            return null;
          },
        ),
        isFalse,
      );
      expect(vpn.importIssue, ImportIssue.cancelled);
      expect(vpn.profiles, isEmpty);
      expect(
        await vpn.addProfileFromUrl(
          'login',
          '$root/sub',
          login: (_) async => ('fixture', 'local-pass'),
        ),
        isTrue,
      );
      final vpnId = vpn.profiles.single.id;
      final savedVpn = await storage.getProfileConfig(vpnId);
      body = body.replaceFirst('test.example', 'replacement.example');
      expect(await vpn.updateProfile(vpnId), isFalse);
      expect(vpn.importIssue, ImportIssue.openVpn);
      expect(await storage.getProfileConfig(vpnId) == savedVpn, isTrue);
      expect(
        await vpn.updateProfile(
          vpnId,
          login: (servers) async {
            expect(servers, ['replacement.example']);
            return ('fixture', 'new-pass');
          },
        ),
        isTrue,
      );
      final changedVpn = await storage.getProfileConfig(vpnId);
      expect(changedVpn!.contains('local-pass'), isFalse);
      expect(changedVpn.contains('new-pass'), isTrue);
      await vpn.deleteProfile(vpnId);
      body = originalBody;
      requests = 0;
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
      expect(provider.importIssue, ImportIssue.webPage);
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
      body = base64Encode(utf8.encode('$reality#HK\n$reality#JP'));
      var realCandidates = 0;
      final supported = ProfilesProvider(
        validateConfig: (probe) async {
          expect(probe, contains('reality'));
          if (probe.contains('probe.invalid')) {
            expect(probe, isNot(contains('cover.example')));
          } else {
            expect(probe, contains('cover.example'));
            realCandidates++;
          }
          return true;
        },
      );
      addTearDown(supported.dispose);
      expect(await supported.addProfileFromUrl('vision', '$root/sub'), isTrue);
      final imported = supported.profiles.last;
      final saved = await storage.getProfileConfig(imported.id);
      expect(jsonDecode(saved!)['proxy-groups'].single['proxies'], [
        'HK',
        'JP',
      ]);
      body = '$link\n${reality.replaceFirst('sid=0012', 'sid=bad')}';
      expect(await supported.updateProfile(imported.id), isFalse);
      expect(supported.importIssue, ImportIssue.vless);
      expect(supported.importNodeNumber, 2);
      expect(supported.importVlessIssue, VlessIssue.shortId);
      expect(supported.error, isNot(contains(key)));
      expect(await storage.getProfileConfig(imported.id), saved);
      expect(realCandidates, 0);

      final previousCount = supported.profiles.length;
      final beforeReview = requests;
      var reviews = 0;
      for (final accept in [false, true]) {
        final added = await supported.addProfileFromUrl(
          'mixed',
          '$root/sub',
          review: (summary) async {
            reviews++;
            expect(summary.first.number, 2);
            expect(summary.first.issue, VlessIssue.shortId);
            expect(summary.skipped, 1);
            expect(summary.kept, 1);
            expect(summary.toString(), isNot(contains(key)));
            expect(supported.profiles.length, previousCount);
            if (accept) body = '<html>unexpected second download</html>';
            return accept;
          },
        );
        expect(added, accept);
        expect(supported.importIssue, accept ? isNull : ImportIssue.cancelled);
        expect(supported.error, isNull);
        expect(supported.profiles.length, previousCount + (accept ? 1 : 0));
      }
      expect(reviews, 2);
      expect(requests, beforeReview + 2);
      final mixed = supported.profiles.last.id;
      final accepted = await storage.getProfileConfig(mixed);
      expect(accepted, SubscriptionContent.prepare(link));
      body = '$link\n${reality.replaceFirst('sid=0012', 'sid=bad')}';
      expect(await supported.updateProfile(mixed), isFalse);
      expect(await storage.getProfileConfig(mixed), accepted);
      expect(await storage.getProfileConfig(imported.id), saved);
      expect(reviews, 2);
      body = '$reality#JP\n$reality#SG';
      expect(await supported.updateProfile(imported.id), isTrue);
      expect(realCandidates, 1);
      expect(supported.importIssue, isNull);
      final refreshed = await storage.getProfileConfig(imported.id);
      expect(jsonDecode(refreshed!)['proxy-groups'].single['proxies'], [
        'JP',
        'SG',
      ]);

      const quic = '''
proxies: [{name: Quic, type: hysteria2, server: quic.example, port: 443, password: hidden, skip-cert-verify: true}]
rules: ['MATCH,Quic']
''';
      body = quic;
      expect(await provider.addProfileFromUrl('quic', '$root/sub'), isTrue);
      expect(provider.unverifiedNodes, 1);
      final quicId = provider.profiles.last.id;
      expect(await storage.getProfileConfig(quicId), quic);
      body = quic.replaceFirst('quic.example', 'new.example');
      expect(await provider.updateProfile(quicId), isTrue);
      expect(provider.unverifiedNodes, 1);
      final safe = await storage.getProfileConfig(quicId);
      expect(safe, body);
      body = quic.replaceFirst('skip-cert-verify: true', 'insecure: true');
      expect(await provider.updateProfile(quicId), isFalse);
      expect(provider.importIssue, ImportIssue.nodeTls);
      expect(provider.unverifiedNodes, 0);
      expect(provider.error, isNot(contains('hidden')));
      expect(await storage.getProfileConfig(quicId), safe);
    }, _Direct());
  });
}
