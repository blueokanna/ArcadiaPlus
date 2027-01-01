import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Loopback extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

// Generate independent test endpoints, keys, names and rules. The only shared
// characteristics with a deployed subscription are the protocol mix and counts.
String _panel() {
  final names = [for (var i = 0; i < 81; i++) 'edge-$i'];
  final key = base64Url
      .encode(List.generate(32, (i) => i + 1))
      .split('=')
      .first;
  return [
    '# synthetic mixed subscription',
    'proxies:',
    for (final (i, name) in names.indexed) ...[
      '  - name: $name',
      '    server: $name.example',
      '    port: ${443 + i}',
      if (i < 48) ...[
        '    type: vless',
        '    uuid: 00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
        '    tls: true',
        '    servername: cover.example',
        '    client-fingerprint: chrome',
        '    flow: xtls-rprx-vision',
        '    reality-opts: {public-key: $key, short-id: "0012"}',
      ] else ...[
        '    type: hysteria2',
        '    password: "00$i"',
        '    sni: quic.example',
        '    skip-cert-verify: true',
      ],
    ],
    'proxy-groups:',
    '  - {name: 选择, type: select, proxies: [自动, 备用, ${names.join(', ')}]}',
    '  - {name: 自动, type: url-test, proxies: [${names.take(48).join(', ')}]}',
    '  - {name: 备用, type: fallback, proxies: [${names.skip(48).join(', ')}]}',
    'rules:',
    for (var i = 0; i < 513; i++) '  - DOMAIN,rule-$i.example,${names[i % 81]}',
    '  - MATCH,选择',
    '',
  ].join('\r\n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  test('malformed YAML never echoes the source line in a proxy error', () {
    const malformed = 'proxies: [{name: entry, password: "private-marker]';
    for (final parse in [
      ConfigConverter.parseProxyConfig,
      ConfigConverter.parseClashConfig,
      ConfigConverter.convertClashYaml,
    ]) {
      expect(
        () => parse(malformed),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'error',
            isNot(contains('private-marker')),
          ),
        ),
      );
    }
  });

  test(
    'file and QR subscription imports retain mixed TLS settings after refresh',
    () async {
      if (native.isNotEmpty) {
        await RustLib.init(
          externalLibrary: ExternalLibrary.open(File(native).absolute.path),
        );
        addTearDown(RustLib.dispose);
      }
      final dir = await Directory.systemTemp.createTemp('arcadia-roundtrip-');
      addTearDown(() => dir.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final store = StorageService.instance;
      await store.init();
      final source = _panel();
      final file = await File('${dir.path}/mixed.yaml').writeAsString(source);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var downloads = 0;
      var body = source;
      server.listen((request) async {
        downloads++;
        request.response.headers.contentType = ContentType(
          'text',
          'yaml',
          charset: 'utf-8',
        );
        request.response.add(utf8.encode(body));
        await request.response.close();
      });
      Future<bool> validate(String wire) async =>
          native.isEmpty || await core.testConfig(configJson: wire);
      final provider = ProfilesProvider(validateConfig: validate);
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      expect(
        await provider.addProfileFromFile(
          'file',
          file.path,
          await file.readAsString(),
        ),
        isTrue,
        reason: provider.error,
      );
      expect(provider.unverifiedNodes, 33);
      final fileId = provider.profiles.single.id;
      final url = 'http://127.0.0.1:${server.port}/mixed';
      final scan = ProfileQrPayload.parse(
        'mihomo://install-config?url=${Uri.encodeComponent(url)}',
      )!;
      expect(scan.subscription.toString(), url);
      expect(downloads, 0);
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          await provider.addProfileFromUrl('url', scan.text),
          isTrue,
          reason: provider.error,
        );
        expect(provider.unverifiedNodes, 33);
        final remoteId = provider.profiles.last.id;
        expect(await store.getProfileConfig(remoteId), source);
        final reload = ProfilesProvider(validateConfig: validate);
        addTearDown(reload.dispose);
        await reload.loadProfiles();
        expect(
          await reload.updateProfile(remoteId),
          isTrue,
          reason: reload.error,
        );
        expect(reload.unverifiedNodes, 33);
        expect(downloads, 2);
        final saved = (await store.getEffectiveProfileConfig(remoteId))!;
        expect(saved, source);
        final parsed = ConfigConverter.parseClashConfig(saved);
        expect(parsed.proxies, hasLength(81));
        expect(parsed.proxyGroups.map((group) => group.name), [
          '选择',
          '自动',
          '备用',
          'GLOBAL',
        ]);
        expect(
          parsed.proxyGroups.last.proxies,
          parsed.proxies.map((p) => p.name),
        );
        expect(parsed.rules, hasLength(514));
        final config = ConfigConverter.convertClashYaml(
          saved,
          requireCompleteRules: true,
        );
        final nodes = config['outbounds'] as List;
        expect(nodes, hasLength(87));
        expect(
          nodes.where((n) => n['outbound_type'] == 'vless'),
          hasLength(48),
        );
        final quic = nodes.where((n) => n['outbound_type'] == 'hysteria2');
        expect(quic, hasLength(33));
        for (final (i, node) in quic.indexed) {
          final options = jsonDecode(node['options']);
          expect(options['skip-cert-verify'], isTrue);
          expect(options['password'], '00${i + 48}');
        }
        expect(await validate(jsonEncode(config)), isTrue);
        body = source.replaceFirst(
          'skip-cert-verify: true',
          'skip-cert-verify: false',
        );
        expect(
          await reload.updateProfile(remoteId),
          isTrue,
          reason: reload.error,
        );
        expect(reload.unverifiedNodes, 32);
        expect(await store.getProfileConfig(remoteId), body);
        expect(await store.getProfileConfig(fileId), source);
        expect(downloads, 3);
      }, _Loopback());
    },
  );
}
