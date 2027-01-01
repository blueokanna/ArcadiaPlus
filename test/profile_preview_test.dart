import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_preview.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import 'support/proxy_engine_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('profile-preview-');
    addTearDown(() => dir.delete(recursive: true));
  });

  const proxy =
      'proxies: [{name: 节点🌍, type: http, server: edge.example, port: 8080}]';
  const group =
      'proxy-groups: [{name: 选择, type: select, proxies: [节点🌍], timeout: 3200}]';
  const dns =
      'dns: {enable: true, nameserver: [https://dns.example/dns-query]}';
  final rules = '  - DOMAIN,one.example,节点🌍\r\n' * 5000;
  final text = '$proxy\r\nrules:\r\n$rules  - MATCH,选择\r\n$group\r\n$dns\r\n';

  test('a verified preview preserves both sides of a UTF-8 block, flow or JSON list', () async {
    final file = File('${dir.path}/preview.yaml');
    for (final value in [
      text,
      '$proxy\n$group\n$dns\nrules:\n${rules.trimRight()}',
      '$proxy\n$group\n$dns\nrules:\n${rules.replaceAll('  -', '-')}',
      jsonEncode({
        'proxies': [
          {
            'name': '节点🌍',
            'type': 'http',
            'server': 'edge.example',
            'port': 8080,
          },
        ],
        'rules': List.filled(6000, 'DOMAIN,one.example,节点🌍'),
        'dns': {
          'nameserver': ['https://dns.example/dns-query'],
        },
      }),
    ]) {
      final prepared = SubscriptionContent.prepareForImport(value);
      expect(prepared.content, value);
      expect(prepared.previewIndex, isNotEmpty);
      await file.writeAsString(value);
      final preview = await ProfilePreview.read(
        file.path,
        prepared.previewIndex,
        null,
      );
      expect(preview, isNotNull);
      expect(preview!.length, lessThan(500));
      expect(loadYaml(preview)['rules'], isEmpty);
      expect(
        ConfigConverter.parseProxyConfig(preview).proxies.single.name,
        '节点🌍',
      );
      expect(
        ConfigConverter.effectiveDns(preview, DnsSettings()),
        ConfigConverter.effectiveDns(value, DnsSettings()),
      );
      expect(await file.readAsString(), value);
      await file.writeAsString(
        value.replaceFirst('one.example', 'two.example'),
      );
      expect(
        await ProfilePreview.read(file.path, prepared.previewIndex, null),
        isNull,
      );
    }
  });

  test(
    'sing-box route rules are isolated from DNS rules and the default action',
    () async {
      final source = jsonEncode({
        'outbounds': [
          {
            'type': 'socks',
            'tag': 'SG',
            'server': 'edge.example',
            'server_port': 1080,
          },
        ],
        'route': {
          'rules': List.filled(3100, {
            'domain_suffix': ['one.example'],
            'outbound': 'SG',
          }),
          'final': 'SG',
        },
      });
      final file = await File('${dir.path}/app.1.nodes').writeAsString(source);
      final index = SubscriptionContent.prepareForImport(source).previewIndex;
      final preview = await ProfilePreview.read(file.path, index, null);
      expect(jsonDecode(preview!)['route'], {'rules': [], 'final': 'SG'});
      expect(
        ConfigConverter.parseProxyConfig(preview).proxies.single.name,
        'SG',
      );
      const comment = '/* 节点 🌍 */\r\n';
      final commented = '$comment$source';
      await file.writeAsString(commented);
      final prepared = SubscriptionContent.prepareForImport(commented);
      expect(prepared.content, commented);
      final short = await ProfilePreview.read(
        file.path,
        prepared.previewIndex,
        null,
      );
      expect(short, '$comment$preview');
      expect(
        ConfigConverter.parseProxyConfig(short!).proxies.single.name,
        'SG',
      );
    },
  );

  test('aliases, shared anchors, malformed offsets and unbounded output cannot be sliced', () async {
    for (final source in [
      'rules: &rules\n$rules\ncopy: *rules',
      'source: &list\n$rules\nrules: *list',
      'rules:\n  - &target MATCH,REJECT\n$rules\ncopy: *target',
      '#${'x' * 525000}\nrules:\n$rules',
    ]) {
      expect(ProfilePreview.index(source, loadYaml(source)), isEmpty);
    }
    for (final index in ['', '9999999:7:${'a' * 64}', '7:9:invalid']) {
      expect(
        await ProfilePreview.read('${dir.path}/missing', index, null),
        isNull,
      );
    }
  });

  test('a verified cut never activates default DNS routes, even with local overrides', () async {
    final file = File('${dir.path}/policy.yaml');
    final source = '$proxy\n$group\nrules:\n$rules  - MATCH,选择\n';
    await file.writeAsString(source);
    final stat = await file.stat();
    final ProfileFileStamp stamp = (
      path: file.path,
      size: stat.size,
      modified: stat.modified,
      revision: 1,
      previewIndex: SubscriptionContent.prepareForImport(source).previewIndex,
    );
    final data = await compute(StorageService.readPreviewData, stamp.preview);
    expect(data.rulesOmitted, true);
    expect(data.source.length, lessThan(500));
    final settings = DnsSettings();
    expect(
      ConfigConverter.effectiveDns(data.source, settings),
      isNot(ConfigConverter.effectiveDns(source, settings)),
    );
    for (final overrides in ['', "rules: ['DOMAIN,extra.example,REJECT']"]) {
      final effective = ProfileRuleOverrides.compose((source, overrides));
      final dns = ConfigConverter.effectiveDns(
        data.source,
        settings,
        overrides: overrides,
        rulesOmitted: data.rulesOmitted,
      );
      expect(dns, ConfigConverter.effectiveDns(effective, settings));
      final candidate = ConfigConverter.convertLatencyCandidate(
        (data.source, GeneralSettings(), settings, const [], false),
        overrides: overrides,
        rulesOmitted: data.rulesOmitted,
      );
      expect(candidate, isNotNull);
      expect(
        candidate,
        ConfigConverter.convertLatencyCandidate((
          effective,
          GeneralSettings(),
          settings,
          const [],
          false,
        )),
      );
    }
    await file.writeAsString('$proxy\nrules: []');
    final fallback = await compute(
      StorageService.readPreviewData,
      stamp.preview,
    );
    expect(fallback.rulesOmitted, false);
    expect(
      ConfigConverter.effectiveDns(
        fallback.source,
        settings,
        rulesOmitted: fallback.rulesOmitted,
      ),
      ConfigConverter.effectiveDns(proxy, settings),
    );
  });

  test('profile import persists just the index, full routing and replacement remain authoritative', () async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.instance;
    await storage.init();
    final provider = ProfilesProvider();
    addTearDown(provider.dispose);
    await provider.loadProfiles();
    expect(
      await provider.addProfileFromFile('Large', 'file', text),
      isTrue,
      reason: provider.error,
    );
    final profile = (await storage.getProfiles()).single;
    expect(profile.previewIndex, isNotEmpty);
    expect(jsonEncode(profile.toJson()).length, lessThan(512));
    await storage.setActiveProfileId(profile.id);
    final stamp = (await storage.resolvedFileStamp(profile.id))!;
    final preview = await compute(StorageService.readPreview, stamp.preview);
    expect(preview.length, lessThan(500));
    expect(await storage.getEffectiveProfileConfig(profile.id), text);
    final engine = FakeEngine();
    addTearDown(engine.dispose);
    final proxies = ProxiesProvider(engine: engine);
    addTearDown(proxies.dispose);
    await proxies.loadFromActiveProfile();
    expect(proxies.selectedGroup?.timeoutMs, 3200);
    expect(proxies.proxies.single.name, '节点🌍');
    final replacement = text.replaceAll('节点', '替换');
    await storage.saveProfileConfig(profile.id, replacement);
    final changed = (await storage.resolvedFileStamp(profile.id))!;
    expect(
      await compute(StorageService.readPreview, changed.preview),
      replacement,
    );
    await proxies.loadFromActiveProfile();
    expect(proxies.proxies.single.name, '替换🌍');
  });
}
