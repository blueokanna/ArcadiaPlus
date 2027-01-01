import 'dart:async';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:yaml/yaml.dart';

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

class _ProfilePreferences extends InMemorySharedPreferencesStore {
  _ProfilePreferences() : super.withData({});

  String? rejectKey;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == rejectKey) {
      rejectKey = null;
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) {
    if (key == rejectKey) {
      rejectKey = null;
      return Future.value(false);
    }
    return super.remove(key);
  }
}

Future<HttpServer> _subscriptionServer() async {
  final dir = await Directory.systemTemp.createTemp('arcadia-import-');
  addTearDown(() => dir.delete(recursive: true));
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
  addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
  SharedPreferences.setMockInitialValues({});
  await StorageService.instance.init();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.parse('https://example.invalid/subscription');
  test(
    'disposing the provider aborts a stalled subscription before it can commit',
    () async {
      final server = await _subscriptionServer();
      final first = server.first;
      final provider = ProfilesProvider();
      final operation = HttpOverrides.runWithHttpOverrides(
        () => provider.addProfileFromUrl(
          'cancelled',
          'http://127.0.0.1:${server.port}/subscription',
        ),
        _LoopbackHttpOverrides(),
      );
      await first.timeout(const Duration(seconds: 5));
      provider.dispose();
      expect(await operation.timeout(const Duration(seconds: 5)), isFalse);
      expect(provider.importIssue, ImportIssue.cancelled);
      expect(await StorageService.instance.getProfiles(), isEmpty);
    },
  );
  test(
    'subscription wrappers preserve signed queries across URL and QR imports',
    () {
      const inner = 'https://example.invalid/sub?sig=a+b%2Fc%3D&id=2&id=3';
      for (final action in [
        'clash://install-config',
        'clash-meta://install-config',
        'clash-verge://install-config',
        'mihomo://install-config',
        'sing-box://import-remote-profile',
      ]) {
        final text = '$action?name=Test&url=${Uri.encodeComponent(inner)}';
        expect(ProfileDownload.subscriptionAddress(text).toString(), inner);
        expect(ProfileQrPayload.parse(text)?.subscription.toString(), inner);
      }
      expect(
        ProfileDownload.subscriptionAddress(
          'clash://install-config?url=https://example.invalid/sub?sig=a+b%2Fc',
        ).query,
        'sig=a+b%2Fc',
      );
      for (final bad in [
        'url=file%3A%2F%2F%2Fprivate',
        'url=https://a.invalid&url=https://b.invalid',
        'url=https%3A%2F%2Fuser%40example.invalid',
        'url=https%3A%2F%2Fa.invalid%0Aprivate',
        'url=https://a.invalid&token=private',
        'url=%ffprivate',
      ]) {
        final text = 'clash://install-config?$bad';
        expect(
          () => ProfileDownload.subscriptionAddress(text),
          throwsA(
            isA<FormatException>().having(
              (e) => e.toString(),
              'redaction',
              isNot(contains('private')),
            ),
          ),
        );
        expect(ProfileQrPayload.parse(text), isNull);
      }
    },
  );

  test(
    'cancelling a response interrupts an incomplete UTF-8 sequence',
    () async {
      final server = await _subscriptionServer();
      final started = Completer<void>();
      server.listen((request) async {
        request.response
          ..bufferOutput = false
          ..add([0xe9, 0x9b]);
        await request.response.flush();
        started.complete();
      });
      final cancelled = Completer<void>();
      final result = HttpOverrides.runWithHttpOverrides(
        () => ProfileDownload.get(
          Uri.http('127.0.0.1:${server.port}', '/subscription'),
          abortTrigger: cancelled.future,
        ),
        _LoopbackHttpOverrides(),
      );
      final check = expectLater(
        result,
        throwsA(isA<http.RequestAbortedException>()),
      );
      await started.future.timeout(const Duration(seconds: 5));
      cancelled.complete();
      await check.timeout(const Duration(seconds: 5));
    },
  );
  test(
    'HTTP errors retain the status and discard subscription secrets',
    () async {
      final server = await _subscriptionServer();
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.query);
        request.response
          ..statusCode = int.parse(request.uri.pathSegments.single)
          ..write('private server diagnostic');
        await request.response.close();
      });
      final provider = ProfilesProvider();
      addTearDown(provider.dispose);
      const query = 'sig=private+A%2BB&group=1&group=2';
      const statuses = [401, 403, 410, 429, 503];
      for (final code in statuses) {
        final url = 'http://127.0.0.1:${server.port}/$code?$query';
        final link =
            'clash-verge://install-config?url=${Uri.encodeComponent(url)}';
        final added = await HttpOverrides.runWithHttpOverrides(
          () => provider.addProfileFromUrl('Test', link),
          _LoopbackHttpOverrides(),
        );
        expect(added, isFalse);
        expect(provider.importIssue, ImportIssue.network);
        expect(provider.importStatus, code);
        expect(provider.error, isNot(contains('private')));
        expect(provider.isLoading, isFalse);
      }
      expect(requests, List.filled(statuses.length, query));
      expect(provider.profiles, isEmpty);
      expect(await StorageService.instance.getProfiles(), isEmpty);
    },
  );
  test(
    'redirect loops stop before a second request and never send fragments',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        expect(request.url.hasFragment, isFalse);
        calls++;
        return http.Response('', 302, headers: {'location': '#other'});
      });
      await expectLater(
        ProfileDownload.get(
          uri.replace(fragment: 'name'),
          clientFactory: () => client,
        ),
        throwsFormatException,
      );
      expect(calls, 1);
    },
  );

  test(
    'runtime readers wait for the YAML and overrides to commit together',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'arcadia-profile-read-',
      );
      addTearDown(() => dir.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService.instance;
      await storage.init();
      final original = ProfileConfig(
        id: 'p',
        name: 'p',
        type: 'file',
        source: 'p',
      );
      const before = 'rules: ["MATCH,DIRECT"]';
      await storage.addProfile(original, content: before);
      final revision = storage.profileRevision;
      final edited = original.copyWith(
        ruleOverrides: 'rules: ["DOMAIN,local.test,REJECT"]',
      );
      for (final reject in [true, false]) {
        final writing = Completer<void>();
        final proceed = Completer<void>();
        final update = storage.saveProfiles(
          [edited],
          afterWrite: () async {
            writing.complete();
            await proceed.future;
            if (reject) throw StateError('rollback');
            await storage.saveProfileConfig('p', 'rules: ["MATCH,REJECT"]');
          },
        );
        await writing.future;
        final read = storage.getEffectiveProfileConfig('p');
        final current = storage.profileStillMatches(revision, 'p', before);
        proceed.complete();
        if (reject) {
          await expectLater(update, throwsStateError);
          expect(await read, before);
        } else {
          await update;
          expect(loadYaml((await read)!)['rules'], [
            'DOMAIN,local.test,REJECT',
            'MATCH,REJECT',
          ]);
        }
        expect(await current, reject);
      }
      final next = await storage.getEffectiveProfileConfig('p');
      await storage.saveProfileConfig('other', before);
      expect(await storage.profileStillMatches(revision, 'p', next!), isTrue);
    },
  );

  test('startup updates due subscriptions and retains invalid, recent or disabled profiles', () async {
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
      request.response.headers.set(
        'subscription-userinfo',
        'upload=40; download=2; total=1000; expire=9999999999999',
      );
      request.response.write(switch (request.uri.path) {
        '/enabled' => updated,
        '/cycle' => 'proxy-groups: [{name: loop, type: select, proxies: [loop]}]\nrules: ["MATCH,loop"]',
        '/native' => 'rules: ["DOMAIN,native.invalid,REJECT", "MATCH,DIRECT"]',
        _ => 'message: expired',
      });
      await request.response.close();
    });

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.instance;
    await storage.init();
    for (final id in [
      'enabled',
      'disabled',
      'invalid',
      'cycle',
      'native',
      'recent',
    ]) {
      await storage.addProfile(
        ProfileConfig(
          id: id,
          name: id,
          type: 'url',
          source: 'http://127.0.0.1:${server.port}/$id',
          lastUpdated: DateTime.now().subtract(
            id == 'recent' ? Duration.zero : const Duration(days: 365),
          ),
          autoUpdate: id != 'disabled',
          ruleOverrides: id == 'enabled'
              ? 'rules: ["DOMAIN,local.example,REJECT"]'
              : '',
        ),
      );
      await storage.saveProfileConfig(id, old);
    }
    final completed = Completer<void>();
    final prepared = <String, bool>{};
    final validated = <String>[];
    final provider = HttpOverrides.runWithHttpOverrides(
      () => ProfilesProvider(
        validateConfig: (json) async {
          validated.add(json);
          return !json.contains('native.invalid');
        },
        onPrepared: (id, _, _, changed, _) async {
          prepared[id] = changed;
          if (prepared.length == 6) completed.complete();
        },
      ),
      _LoopbackHttpOverrides(),
    );
    addTearDown(provider.dispose);
    await completed.future.timeout(const Duration(seconds: 10));

    expect(requests, ['/enabled', '/invalid', '/cycle', '/native']);
    expect(validated, hasLength(2));
    expect(validated.first, contains('changed.example'));
    expect(validated.last, contains('native.invalid'));
    expect(prepared, {
      'enabled': true,
      'disabled': false,
      'invalid': false,
      'cycle': false,
      'native': false,
      'recent': false,
    });
    expect(await storage.getProfileConfig('enabled'), updated);
    final enabled = (await storage.getProfiles()).firstWhere(
      (p) => p.id == 'enabled',
    );
    expect(enabled.usedTraffic, 42);
    expect(enabled.totalTraffic, 1000);
    expect(enabled.expiresAt, isNull);
    final effective = loadYaml(
      (await storage.getEffectiveProfileConfig('enabled'))!,
    );
    expect(effective['rules'], [
      'DOMAIN,local.example,REJECT',
      'DOMAIN,changed.example,DIRECT',
      'MATCH,DIRECT',
    ]);
    expect(await storage.getProfileConfig('disabled'), old);
    expect(await storage.getProfileConfig('invalid'), old);
    expect(await storage.getProfileConfig('cycle'), old);
    expect(await storage.getProfileConfig('native'), old);
    const candidate = 'https://example.invalid/panel?q=a+b%2Fc&v=2';
    expect(
      await provider.editProfile(
        id: 'enabled',
        source: 'clash://install-config?url=${Uri.encodeComponent(candidate)}',
      ),
      isTrue,
    );
    expect(
      await provider.editProfile(
        id: 'enabled',
        source: 'https://user:secret@example.invalid',
      ),
      isFalse,
    );
    expect(provider.importIssue, ImportIssue.address);
    expect(provider.error, isNot(contains('secret')));
    final saved = (await storage.getProfiles()).firstWhere(
      (p) => p.id == 'enabled',
    );
    expect(saved.source, candidate);
    expect(await storage.getProfileConfig('enabled'), updated);
  });
  test(
    'a failed profile write restores YAML, quota and offline rules together',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'arcadia-commit-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      SharedPreferences.resetStatic();
      final preferences = _ProfilePreferences();
      SharedPreferencesStorePlatform.instance = preferences;
      final storage = StorageService.instance;
      await storage.init();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String profile(String source) =>
          '''
rule-providers:
  names:
    type: http
    behavior: domain
    url: https://rules.example/$source
rules: ['RULE-SET,names,REJECT', 'MATCH,DIRECT']
''';
      final payloads = {'/old': 'old.test', '/new': 'new.test'};
      final service = RuleProviderService(
        storageRoot: () async => directory,
        client: MockClient((request) async {
          final body = payloads[request.url.path];
          return http.Response(body ?? '', body == null ? 404 : 200);
        }),
      );
      addTearDown(service.dispose);
      final old = profile('old');
      final updated = profile('new');
      var response = updated;
      server.listen((request) async {
        request.response.headers.set('subscription-userinfo', 'download=42');
        request.response.write(response);
        await request.response.close();
      });
      const id = 'commit';
      await storage.addProfile(
        ProfileConfig(
          id: id,
          name: id,
          type: 'url',
          source: 'http://127.0.0.1:${server.port}/sub',
          usedTraffic: 10,
        ),
      );
      await storage.saveProfileConfig(id, old);
      final previous = await service.prepare(id, old);
      expect(previous.paths, contains('names'));
      payloads.remove('/old');
      var validations = 0;
      var rejectCandidate = true;
      final provider = ProfilesProvider(
        ruleProviders: service,
        validateConfig: (_) async {
          validations++;
          if (rejectCandidate) throw StateError('private-subscription');
          return true;
        },
      );
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      Future<bool> update() => HttpOverrides.runWithHttpOverrides(
        () => provider.updateProfile(id),
        _LoopbackHttpOverrides(),
      );
      response = updated.replaceFirst(
        'type: http',
        'type: file\n    path: private.list',
      );
      expect(await update(), isFalse);
      expect(validations, 0);
      expect(await storage.getProfileConfig(id), old);
      expect((await storage.getProfiles()).single.usedTraffic, 10);
      response = updated;
      expect(await update(), isFalse);
      expect(provider.importIssue, ImportIssue.engine);
      expect(provider.error, isNot(contains('private-subscription')));
      expect(validations, 1);
      expect(await storage.getProfileConfig(id), old);
      expect((await storage.getProfiles()).single.usedTraffic, 10);
      expect(
        (await service.prepare(id, old, allowNetwork: false)).paths,
        previous.paths,
      );
      rejectCandidate = false;
      preferences.rejectKey = 'flutter.profiles';
      expect(await update(), isFalse);
      expect(provider.importIssue, ImportIssue.storage);
      expect(validations, 2);
      expect(await storage.getProfileConfig(id), old);
      expect((await storage.getProfiles()).single.usedTraffic, 10);
      expect(provider.profiles.single.usedTraffic, 10);
      expect(
        (await service.prepare(id, old, allowNetwork: false)).paths,
        previous.paths,
      );
      expect(await update(), isTrue);
      expect(provider.importIssue, isNull);
      expect(provider.error, isNull);
      expect(await storage.getProfileConfig(id), updated);
      expect((await storage.getProfiles()).single.usedTraffic, 42);
      // An editor opened before the download must not replace the new profile.
      expect(
        await provider.saveProfileConfigContent(
          id,
          'rules: ["MATCH,REJECT"]',
          originalContent: old,
        ),
        isFalse,
      );
      expect(provider.error, contains('Reopen'));
      expect(await storage.getProfileConfig(id), updated);
      // The next subscription response is byte-identical, but its external
      // provider changed. A rejection must preserve the last accepted file.
      final beforeRefresh = validations;
      payloads['/new'] = 'unexpected.test';
      rejectCandidate = true;
      expect(await update(), isFalse);
      expect(provider.importIssue, ImportIssue.engine);
      expect(validations, beforeRefresh + 1);
      expect(provider.error, isNot(contains('private-subscription')));
      payloads.remove('/new');
      final saved = await service.prepare(id, updated, allowNetwork: false);
      expect(await File(saved.paths['names']!).readAsLines(), [
        'full:new.test',
      ]);
    },
  );

  test(
    'file imports and edits preserve the last usable configuration',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'arcadia-editor-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      SharedPreferences.resetStatic();
      final preferences = _ProfilePreferences();
      SharedPreferencesStorePlatform.instance = preferences;
      final storage = StorageService.instance;
      await storage.init();
      final prepared = <String>[];
      var accept = false;
      final provider = ProfilesProvider(
        validateConfig: (_) async => accept,
        onPrepared: (id, _, _, changed, _) async {
          if (changed) prepared.add((await storage.getProfileConfig(id))!);
        },
      );
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      const invalid = 'rules: ["MATCH,private-missing-target"]';
      const original = 'rules: ["MATCH,REJECT"]';
      const edited = 'rules: ["DOMAIN,one.example,DIRECT", "MATCH,REJECT"]';
      expect(
        await provider.addProfileFromFile('local', 'clipboard', invalid),
        isFalse,
      );
      expect(provider.error, isNot(contains('private-missing-target')));
      expect(await storage.getProfiles(), isEmpty);
      expect(
        await provider.addProfileFromFile('local', 'local.yaml', original),
        isTrue,
      );
      final id = provider.profiles.single.id;
      expect(await provider.saveProfileConfigContent(id, invalid), isFalse);
      expect(await provider.saveProfileConfigContent(id, edited), isFalse);
      expect(await storage.getProfileConfig(id), original);
      accept = true;
      preferences.rejectKey = 'flutter.profiles';
      expect(await provider.saveProfileConfigContent(id, edited), isFalse);
      expect(await storage.getProfileConfig(id), original);
      expect(prepared, isEmpty);
      expect(await provider.saveProfileConfigContent(id, edited), isTrue);
      expect(await storage.getProfileConfig(id), edited);
      expect(prepared, [edited]);

      const overrides = '''
rule-providers:
  local-domains:
    type: inline
    behavior: domain
    payload: ['+.local.example']
rules: ['RULE-SET,local-domains,REJECT']
''';
      expect(
        await provider.saveRuleOverrides(id, overrides, original: ''),
        isTrue,
      );
      expect(await storage.getProfileConfig(id), edited);
      final effective = loadYaml(
        (await storage.getEffectiveProfileConfig(id))!,
      );
      expect(effective['rules'].first, 'RULE-SET,local-domains,REJECT');
      const rejected = 'rules: ["DOMAIN,invalid.example,missing-target"]';
      expect(
        await provider.saveRuleOverrides(
          id,
          rejected,
          original: overrides.trim(),
        ),
        isFalse,
      );
      expect(await provider.saveRuleOverrides(id, '', original: ''), isFalse);
      expect(
        (await storage.getProfiles()).single.ruleOverrides,
        overrides.trim(),
      );
      expect(
        await provider.saveRuleOverrides(id, '', original: overrides.trim()),
        isTrue,
      );
      expect(await storage.getEffectiveProfileConfig(id), edited);
    },
  );

  test(
    'a failed YAML install or selection write keeps the saved profile usable',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'arcadia-profile-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      SharedPreferences.resetStatic();
      final preferences = _ProfilePreferences();
      SharedPreferencesStorePlatform.instance = preferences;
      final storage = StorageService.instance;
      await storage.init();
      final profile = ProfileConfig(
        id: 'file',
        name: 'local',
        type: 'file',
        source: 'local.yaml',
      );
      final conflict = await Directory('${directory.path}/profiles/file.yaml')
          .create();
      const content = 'rules: ["MATCH,DIRECT"]';
      await expectLater(
        storage.addProfile(profile, content: content),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.getProfiles(), isEmpty);
      await conflict.delete();
      await storage.addProfile(profile, content: content);
      final provider = ProfilesProvider();
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      preferences.rejectKey = 'flutter.activeProfileId';
      expect(await provider.selectProfile(profile.id), isFalse);
      expect(provider.activeProfileId, isNull);
      expect(await storage.getActiveProfileId(), isNull);
      expect(await provider.selectProfile(profile.id), isTrue);
      preferences.rejectKey = 'flutter.activeProfileId';
      await provider.deleteProfile(profile.id);
      expect(provider.activeProfileId, profile.id);
      expect(await storage.getActiveProfileId(), profile.id);
      expect((await storage.getProfiles()).single.id, profile.id);
      expect(await storage.getProfileConfig(profile.id), content);
      await provider.deleteProfile(profile.id);
      expect(await storage.getActiveProfileId(), isNull);
      expect(await storage.getProfiles(), isEmpty);
      expect(await storage.getProfileConfig(profile.id), isNull);
    },
  );

  test(
    'reorder and manual edits roll back independently of the active profile',
    () async {
      final directory = await Directory.systemTemp.createTemp('arcadia-order-');
      addTearDown(() => directory.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      SharedPreferences.resetStatic();
      final prefs = _ProfilePreferences();
      SharedPreferencesStorePlatform.instance = prefs;
      final storage = StorageService.instance;
      await storage.init();
      const original = '''proxies: [{name: first, type: http, server: edge.example, port: 8080}]
proxy-groups: [{name: Proxy, type: select, proxies: [first]}]
rules: ['MATCH,Proxy']
''';
      for (final id in ['imported', 'manual']) {
        await storage.addProfile(
          ProfileConfig(
            id: id,
            name: id,
            type: 'file',
            source: id == 'manual' ? id : 'local.yaml',
          ),
          content: original,
        );
      }
      final provider = ProfilesProvider(validateConfig: (_) async => true);
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      expect(await provider.selectProfile('imported'), isTrue);
      final reordered = ['manual', 'imported'];
      prefs.rejectKey = 'flutter.profiles';
      expect(await provider.saveProfileOrder(reordered), isFalse);
      expect(provider.profiles.map((p) => p.id), ['imported', 'manual']);
      expect((await storage.getProfiles()).map((p) => p.id), [
        'imported',
        'manual',
      ]);
      final saving = provider.saveProfileOrder(reordered);
      reordered.clear();
      expect(await saving, isTrue);
      expect(await provider.saveProfileOrder(['manual']), isFalse);
      final refreshed = (await storage.getProfiles())
          .singleWhere((profile) => profile.id == 'imported')
          .copyWith(name: 'Updated by another operation');
      final updating = storage.updateProfile(refreshed);
      final ordering = provider.saveProfileOrder(['manual', 'imported']);
      await updating;
      expect(await ordering, isTrue);
      expect(provider.profiles.last.name, refreshed.name);
      expect((await storage.getProfiles()).last.name, refreshed.name);
      final edited = original.replaceAll('first', 'updated');
      Future<bool> save() => provider.saveProfileConfigContent(
        'manual',
        edited,
        originalContent: original,
      );
      prefs.rejectKey = 'flutter.profiles';
      expect(await save(), isFalse);
      expect(await storage.getProfileConfig('manual'), original);
      expect(await save(), isTrue);
      expect(await save(), isFalse);
      expect(provider.error, contains('Reopen'));
      await provider.loadProfiles();
      expect(provider.profiles.map((p) => p.id), ['manual', 'imported']);
      expect(provider.activeProfileId, 'imported');
      expect(await storage.getProfileConfig('manual'), edited);
      expect(await storage.getProfileConfig('imported'), original);
    },
  );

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
  test(
    'UTF-8 spans chunks and the limit counts bytes before decoding',
    () async {
      http.StreamedResponse split() => http.StreamedResponse(
        Stream.fromIterable([
          [0xef],
          [0xbb, 0xbf, 0xe9],
          [0x9b],
          [0xaa],
        ]),
        200,
      );
      expect(await ProfileDownload.readText(split(), 6), '雪');
      await expectLater(
        ProfileDownload.readText(split(), 5),
        throwsA(isA<SubscriptionTooLarge>()),
      );
      final truncated = _Client(
        () async => http.StreamedResponse(Stream.value([0xe9, 0x9b]), 200),
      );
      await expectLater(
        ProfileDownload.get(uri, clientFactory: () => truncated),
        throwsA(
          isA<SubscriptionEncoding>().having((e) => e.source, 'source', isNull),
        ),
      );
      expect(truncated.closed, isTrue);
    },
  );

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
  test('invalid and oversized chunks release the body subscription', () async {
    for (final malformed in [false, true]) {
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final client = _Client(
        () async => http.StreamedResponse(body.stream, 200),
      );
      body.add(malformed ? [0xff] : [65, 66]);
      await expectLater(
        ProfileDownload.get(uri, clientFactory: () => client, byteLimit: 1),
        throwsA(
          malformed ? isA<SubscriptionEncoding>() : isA<SubscriptionTooLarge>(),
        ),
      );
      expect(cancelled, isTrue);
      expect(client.closed, isTrue);
      await body.close();
    }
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
