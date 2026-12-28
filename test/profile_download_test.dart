import 'dart:async';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.parse('https://example.invalid/subscription');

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

      String profile(File source) =>
          '''
rule-providers:
  names:
    type: file
    behavior: domain
    path: '${source.path.replaceAll('\\', '/')}'
rules: ['RULE-SET,names,REJECT', 'MATCH,DIRECT']
''';
      final original = await File('${directory.path}/old.list')
          .writeAsString('old.test');
      final replacement = await File('${directory.path}/new.list')
          .writeAsString('new.test');
      final old = profile(original);
      final updated = profile(replacement);
      server.listen((request) async {
        request.response.headers.set('subscription-userinfo', 'download=42');
        request.response.write(updated);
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
      final service = RuleProviderService.instance;
      final previous = await service.prepare(id, old);
      expect(previous.paths, contains('names'));
      await original.delete();
      var validations = 0;
      var rejectCandidate = true;
      final provider = ProfilesProvider(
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
      await replacement.writeAsString('unexpected.test');
      rejectCandidate = true;
      expect(await update(), isFalse);
      expect(provider.importIssue, ImportIssue.engine);
      expect(validations, beforeRefresh + 1);
      expect(provider.error, isNot(contains('private-subscription')));
      await replacement.delete();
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
