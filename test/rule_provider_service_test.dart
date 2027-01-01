import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/qx_filter.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/rule_document.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';

String httpProfile({
  String behavior = 'domain',
  String url = 'https://rules.example.com/reject.yaml',
  int interval = 86400,
}) =>
    '''
rule-providers:
  reject:
    type: http
    behavior: $behavior
    url: "$url"
    interval: $interval
''';

String fileProfile(String path, {String behavior = 'ipcidr'}) =>
    '''
rule-providers:
  manual:
    type: file
    behavior: $behavior
    path: "$path"
''';

void main() {
  late Directory sandbox;
  late Directory support;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('arcadiaplus-rule-providers');
    support = Directory('${sandbox.path}/support')..createSync(recursive: true);
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  RuleProviderService serviceWith(MockClient client) =>
      RuleProviderService(client: client, storageRoot: () async => support);

  test(
    'large inline lists retain the existing JSON cache fingerprint',
    () async {
      final service = serviceWith(
        MockClient((_) async => throw StateError('offline')),
      );
      addTearDown(service.dispose);
      final payload = List.generate(4200, (i) => 'example-$i.test');
      final source = jsonEncode({
        'rule-providers': {
          'local': {'type': 'inline', 'behavior': 'domain', 'payload': payload},
        },
      });
      final result = await service.prepare('profile', source);
      expect(result.entryCount, payload.length);
      final metadata = File(
        '${support.path}/rule-providers/profile/local.meta.json',
      );
      final stored = jsonDecode(await metadata.readAsString());
      expect(
        stored['inlineFingerprint'],
        sha256.convert(utf8.encode(jsonEncode(payload))).toString(),
      );
      expect((await service.prepare('profile', source)).paths, result.paths);
    },
  );

  const qxUrl = 'https://rules.test/private.conf?id=a%2Bb';
  const qxBody =
      '; comment\nhost,one.example,reject\nip6-cidr,2001:db8::/32,reject,no-resolve';
  String qx(
    String body, {
    String? force,
    int interval = 172800,
    bool local = false,
  }) => QxFilter.preview((
    text: body,
    url: qxUrl,
    interval: interval,
    force: force,
    fallback: null,
    localOnly: local,
  )).document;

  test('QX provider pins actions and retains the last valid filter across failed refreshes', () async {
    var body = qxBody;
    var requests = 0;
    final service = serviceWith(
      MockClient((request) async {
        requests++;
        expect(request.url.toString(), qxUrl);
        if (requests > 1) expect(request.headers['If-None-Match'], 'v1');
        if (body == 'redirect') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://other.test'},
          );
        }
        if (body == 'unchanged') return http.Response('', 304);
        return http.Response(body, 200, headers: {'etag': 'v1'});
      }),
    );
    addTearDown(service.dispose);
    final draft = RuleDocument.merge(('', qx(body), null)).text;
    final profile = ProfileRuleOverrides.compose((
      'rules: ["MATCH,DIRECT"]',
      draft,
    ));
    final provider = (jsonDecode(profile)['rule-providers'] as Map).keys.single;
    expect(jsonDecode(profile)['rules'], [
      'RULE-SET,$provider,REJECT',
      'MATCH,DIRECT',
    ]);
    final original = (await service.prepare('qx', profile)).paths[provider]!;
    expect(await File(original).readAsLines(), [
      'DOMAIN,one.example',
      'IP-CIDR6,2001:db8::/32,no-resolve',
    ]);
    expect((await service.prepare('qx', profile)).paths[provider], original);
    expect(requests, 1);
    for (final invalid in [
      'host,x.test,direct',
      'host,x.test,reject,force-cellular',
      '[dns]\nno-ipv6',
      'redirect',
    ]) {
      body = invalid;
      final kept = await service.prepare('qx', profile, force: true);
      expect(kept.states.single.error, isNotNull);
      expect(kept.paths[provider], original);
    }
    body = 'unchanged';
    expect(
      (await service.prepare('qx', profile, force: true)).paths[provider],
      original,
    );
    body = 'host-suffix,new.test,REJECT';
    final refreshed = await service.prepare('qx', profile, force: true);
    expect(refreshed.paths[provider], isNot(original));
    expect(
      await File(refreshed.paths[provider]!).readAsString(),
      'DOMAIN-SUFFIX,new.test\n',
    );
    expect(requests, 7);
  });

  test('QX copies and providers confine implicit wildcards to one DNS label', () async {
    var body =
        'DOMAIN-SUFFIX,cas.*.criteo.com,REJECT\nhost,img?.test.,REJECT\nhost-suffix,util-**.example.org,REJECT\nhost,exact.test.,REJECT\nhost-wildcard,*.explicit.test,REJECT';
    final service = serviceWith(
      MockClient((_) async => http.Response(body, 200)),
    );
    addTearDown(service.dispose);
    final profile = qx(body);
    final path = (await service.prepare('qx', profile)).paths.values.single;
    final conditions = await File(path).readAsLines();
    expect(conditions, [
      r'DOMAIN-REGEX,(?:^|[.])cas[.][^.]+[.]criteo[.]com[.]?$',
      r'DOMAIN-REGEX,^img[^.][.]test[.]?$',
      r'DOMAIN-REGEX,(?:^|[.])util-[^.]*[.]example[.]org[.]?$',
      'DOMAIN,exact.test',
      'DOMAIN-WILDCARD,*.explicit.test',
    ]);
    final local = RuleDocument.merge(('', qx(body, local: true), null));
    expect(jsonDecode(local.text)['rules'], [
      for (final line in conditions) '$line,REJECT',
    ]);
    for (final invalid in [
      'host-suffix,*,REJECT',
      'host-suffix,*..test,REJECT',
      'host-suffix,*.test..,REJECT',
      'host,exact.test..,REJECT',
      'host,.,REJECT',
      'host-suffix,(x|y)*.test,REJECT',
      'host-suffix,x[0-9]*.test,REJECT',
      'host-suffix,x*.test/abc,REJECT',
      'host-wildcard,${'x' * 4097},REJECT',
      'host-suffix,x*.test,REJECT\n' * 4097,
    ]) {
      body = invalid;
      expect(() => qx(body), throwsFormatException);
      final kept = await service.prepare('qx', profile, force: true);
      expect(kept.states.single.error, isNotNull);
      expect(kept.paths.values.single, path);
    }
    final meta = File(path).parent
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.meta.json'));
    final data = jsonDecode(await meta.readAsString()) as Map;
    data.remove('qxValidationVersion');
    await meta.writeAsString(jsonEncode(data));
    expect(
      (await service.prepare('qx', profile, allowNetwork: false)).paths,
      isEmpty,
    );
  });

  test('QX forced policy applies to every row without authorizing modifiers', () async {
    const body =
        'HOST,a.example,REJECT\nhost-keyword,ads,DIRECT\nip-cidr,192.0.2.0/24,no-resolve';
    final profile = qx(body, force: 'home');
    expect((jsonDecode(profile)['rules'] as List).single, endsWith(',home'));
    final service = serviceWith(
      MockClient((_) async => http.Response(body, 200)),
    );
    addTearDown(service.dispose);
    final first = await service.prepare('qx', profile);
    expect(await File(first.paths.values.single).readAsLines(), [
      'DOMAIN,a.example',
      'DOMAIN-KEYWORD,ads',
      'IP-CIDR,192.0.2.0/24,no-resolve',
    ]);
    final restricted = qx('host,a.example,REJECT');
    expect(
      (await service.prepare(
        'qx',
        qx(body, force: 'DIRECT'),
        allowNetwork: false,
      )).paths,
      isEmpty,
    );
    expect(
      (await service.prepare('qx', restricted, allowNetwork: false)).paths,
      isEmpty,
    );
    for (final bad in [
      'host,x,force-cellular',
      'host,x,direct,extended-matching',
      'host,x,via-interface=lo',
      '[rewrite_local]',
      'host,x,reject-200',
    ]) {
      expect(() => qx(bad, force: 'home'), throwsFormatException);
    }
  });

  test(
    'QX validates edited rules and provider metadata before a download',
    () async {
      var requests = 0;
      final service = serviceWith(
        MockClient((_) async {
          requests++;
          return http.Response(qxBody, 200);
        }),
      );
      addTearDown(service.dispose);
      final source = jsonDecode(qx(qxBody)) as Map;
      final providers = source['rule-providers'] as Map;
      final name = providers.keys.single;
      final spec = providers[name] as Map;
      for (final change in [
        {'rules': []},
        {'rule_providers': providers},
        {
          'rules': ['SUB-RULE,(DOMAIN,one.test),other'],
          'sub-rules': {
            'other': ['RULE-SET,$name,REJECT'],
          },
        },
        {
          'rules': ['RULE-SET,,REJECT'],
          'rule-providers': {'': spec},
        },
        {
          'rules': ['RULE-SET,$name,DIRECT'],
        },
        {
          'rules': ['RULE-SET,$name,REJECT', 'RULE-SET,$name,DIRECT'],
        },
        {
          'sub-rules': {
            'other': ['AND,((RULE-SET,$name),(DOMAIN,a.test)),DIRECT'],
          },
        },
        for (final override in [
          {'interval': -1},
          {'interval': 1 << 31},
          {'qx-force-policy': 'DIRECT'},
          {'format': 'text'},
          {'url': 'https://user@rules.test/list'},
          {'path': 'unexpected'},
          {
            'payload': ['DOMAIN,a.test'],
          },
        ])
          {
            'rule-providers': {
              name: {...spec, ...override},
            },
          },
      ]) {
        final edited = jsonEncode({...source, ...change});
        await expectLater(service.prepare('qx', edited), throwsFormatException);
        expect(
          () => ConfigConverter.convertClashYaml(edited),
          throwsFormatException,
        );
      }
      expect(requests, 0);
    },
  );

  test('refresh validates new and restored content before changing the offline cache', () async {
    var body = qxBody;
    var accept = true;
    var validated = 0;
    var commits = 0;
    final service = serviceWith(
      MockClient(
        (_) async => body.isEmpty
            ? http.Response('', 304)
            : http.Response(body, 200, headers: {'etag': 'version-$commits'}),
      ),
    );
    addTearDown(service.dispose);
    final profile = qx(qxBody);
    Future<RuleProviderReport> refresh() => service.prepare(
      'qx',
      profile,
      force: true,
      validateUpdatesOnly: true,
      validate: (candidate) async {
        validated++;
        expect(File(candidate.paths.values.single).existsSync(), isTrue);
        if (!accept) throw StateError('rejected');
      },
      persist: () async {
        commits++;
      },
    );
    Future<RuleProviderReport> offline() => service.prepare(
      'qx',
      profile,
      preferCache: true,
      allowNetwork: false,
      validateUpdatesOnly: true,
      validate: (_) async => fail('unexpected validation on cache hit'),
    );
    final first = await refresh();
    expect((await refresh()).paths, first.paths);
    body = '';
    expect((await refresh()).paths, first.paths);
    expect(validated, 1);
    body = 'host,new.test,reject';
    final next = await refresh();
    expect(next.paths, isNot(first.paths));
    expect(validated, 2);
    accept = false;
    for (final rejected in [qxBody, 'host,unseen.test,reject']) {
      body = rejected;
      await expectLater(refresh(), throwsStateError);
      expect((await offline()).paths, next.paths);
      expect(commits, 4);
    }
    expect(validated, 4);
    expect(File(first.paths.values.single).existsSync(), isTrue);
    expect(
      File(next.paths.values.single).parent
          .listSync()
          .where((f) => f.path.endsWith('.rules')),
      hasLength(2),
    );
  });

  test(
    'QX revalidates identical bytes when the stored approval expires',
    () async {
      final service = serviceWith(
        MockClient((_) async => http.Response(qxBody, 200)),
      );
      addTearDown(service.dispose);
      final profile = qx(qxBody);
      final initial = await service.prepare('qx', profile);
      final meta = File(initial.paths.values.single).parent
          .listSync()
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('.meta.json'));
      final data = jsonDecode(await meta.readAsString()) as Map;
      data['qxValidationVersion'] = QxFilter.validationVersion - 1;
      final obsolete = jsonEncode(data);
      await meta.writeAsString(obsolete);
      var checks = 0;
      Future<RuleProviderReport> retry() => service.prepare(
        'qx',
        profile,
        preferCache: true,
        validateUpdatesOnly: true,
        validate: (candidate) async {
          expect(candidate.paths, initial.paths);
          if (++checks == 1) throw StateError('rejected');
        },
      );
      await expectLater(retry(), throwsStateError);
      expect(await meta.readAsString(), obsolete);
      expect(
        (await service.prepare('qx', profile, allowNetwork: false)).paths,
        isEmpty,
      );
      expect((await retry()).paths, initial.paths);
      expect((await retry()).paths, initial.paths);
      expect(checks, 2);
    },
  );

  test('QX respects long intervals, rolls back rejected updates and verifies 304 cache bytes', () async {
    var requests = 0;
    final service = serviceWith(
      MockClient((request) async {
        requests++;
        if (requests == 3) {
          expect(request.headers.containsKey('If-None-Match'), isFalse);
          return http.Response('', 304);
        }
        return http.Response(
          requests == 1 ? qxBody : 'host,new.test,reject',
          200,
          headers: {'etag': 'v$requests'},
        );
      }),
    );
    addTearDown(service.dispose);
    final profile = qx(qxBody);
    final path = (await service.prepare('qx', profile)).paths.values.single;
    final meta = File(path).parent
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.meta.json'));
    final data = jsonDecode(await meta.readAsString()) as Map;
    data['updatedAt'] = DateTime.now()
        .subtract(const Duration(hours: 36))
        .toIso8601String();
    await meta.writeAsString(jsonEncode(data));
    expect((await service.prepare('qx', profile)).paths.values.single, path);
    expect(requests, 1);
    await expectLater(
      service.prepare(
        'qx',
        profile,
        force: true,
        validate: (candidate) async {
          expect(candidate.paths.values.single, isNot(path));
          throw const FormatException('Invalid subscription');
        },
      ),
      throwsFormatException,
    );
    expect(
      (await service.prepare(
        'qx',
        profile,
        allowNetwork: false,
      )).paths.values.single,
      path,
    );
    await File(path).writeAsString('DOMAIN,unverified.test\n');
    expect(
      (await service.prepare(
        'qx',
        profile,
        preferCache: true,
        allowNetwork: false,
      )).paths,
      isEmpty,
    );
    expect((await service.prepare('qx', profile)).paths, isEmpty);
    expect(requests, 3);
  });

  test(
    'QX preserves order and never schedules local or device-limited copies',
    () {
      for (final document in [
        qx(qxBody, interval: -1),
        qx(qxBody, local: true),
        qx('host,one.test,direct\nhost,two.test,reject'),
        qx('user-agent,Client*,reject'),
      ]) {
        expect(jsonDecode(document), isNot(contains('rule-providers')));
        expect(document, isNot(contains('rules.test')));
      }
      expect(jsonDecode(qx(qxBody, interval: -1))['rules'], [
        'DOMAIN,one.example,REJECT',
        'IP-CIDR6,2001:db8::/32,REJECT,no-resolve',
      ]);
      expect(() => qx('host,example.test'), throwsA(isA<MissingQxTarget>()));
    },
  );

  test(
    'QX keeps quoted comment markers and validates every action and modifier',
    () {
      const body =
          'user-agent,"Client #1 ; // worker*",reject // local\n'
          'ip-cidr,192.0.2.0/24,直接,no-resolve ; keep\n'
          'host,example.test,direct # comment,extra';
      expect(jsonDecode(qx(body))['rules'], [
        'USER-AGENT,"Client #1 ; // worker*",REJECT',
        'IP-CIDR,192.0.2.0/24,直接,no-resolve',
        'DOMAIN,example.test,DIRECT',
      ]);
      for (final bad in [
        'ip-cidr,192.0.2.0/24,,no-resolve',
        'ip-cidr,192.0.2.0/24,proxy,extra,no-resolve',
        'ip-cidr,192.0.2.0/24,proxy,no-resolve,no-resolve',
        'host,x.test,reject,no-resolve',
        'host,x.test,direct,',
        'host,x.test,${',' * 32000}',
      ]) {
        expect(() => qx(bad, force: 'REJECT'), throwsFormatException);
      }
    },
  );

  test(
    'domain blocks keep Unicode and newlines across long payloads',
    () async {
      final service = serviceWith(
        MockClient((_) async => throw StateError('offline')),
      );
      addTearDown(service.dispose);
      final large = 'keyword:${'字' * 22000}';
      final entries = ['a.test', large, '+.after.test', 'keyword:東京'];
      final report = await service.prepare(
        'buffer',
        jsonEncode({
          'rule-providers': {
            'local': {
              'type': 'inline',
              'behavior': 'domain',
              'payload': entries,
            },
          },
        }),
      );
      expect(await File(report.paths['local']!).readAsLines(), [
        'full:a.test',
        ...entries.skip(1),
      ]);
    },
  );

  test(
    'a rejected subscription keeps its old rules available offline',
    () async {
      final service = serviceWith(
        MockClient(
          (request) async => http.Response(
            request.url.path == '/new' ? 'new.test' : 'old.test',
            200,
            headers: {'etag': request.url.path},
          ),
        ),
      );
      addTearDown(service.dispose);
      final old = httpProfile();
      final updated = httpProfile(url: 'https://rules.example.com/new');
      final saved = await service.prepare('sub', old);
      Future<RuleProviderReport> offline(String profile) => service.prepare(
        'sub',
        profile,
        preferCache: true,
        allowNetwork: false,
      );
      late File candidate;
      await expectLater(
        service.prepare(
          'sub',
          updated,
          validate: (report) async {
            candidate = File(report.paths['reject']!);
            expect(await candidate.readAsLines(), ['full:new.test']);
            expect((await offline(old)).paths, saved.paths);
            throw const FormatException('group cycle');
          },
        ),
        throwsFormatException,
      );
      expect(await candidate.exists(), isFalse);
      expect((await offline(old)).paths, saved.paths);
      expect((await offline(updated)).paths, isEmpty);

      final accepted = await service.prepare(
        'sub',
        updated,
        validate: (report) async {
          expect(report.paths['reject'], candidate.path);
        },
      );
      expect((await offline(updated)).paths, accepted.paths);
      expect(await candidate.readAsLines(), ['full:new.test']);
      expect((await offline(old)).paths, isEmpty);
    },
  );

  test(
    'offline readers cannot observe a failed multi-provider commit',
    () async {
      final service = serviceWith(
        MockClient(
          (request) async =>
              http.Response('${request.url.pathSegments.last}.test', 200),
        ),
      );
      addTearDown(service.dispose);
      const original = '''
rule-providers:
  one: {type: http, behavior: domain, url: https://rules.example/old}
''';
      const candidate = '''
rule-providers:
  one: {type: http, behavior: domain, url: https://rules.example/new}
  two: {type: http, behavior: domain, url: https://rules.example/added}
''';
      final saved = await service.prepare('multi', original);
      final folder = File(saved.paths['one']!).parent;
      final files = folder.listSync().map((item) => item.path).toSet();
      final writing = Completer<void>();
      final finish = Completer<void>();
      final update = service.prepare(
        'multi',
        candidate,
        persist: () async {
          writing.complete();
          await finish.future;
          throw const FileSystemException('write failed');
        },
      );
      await writing.future;
      Future<RuleProviderReport> offline(String profile) => service.prepare(
        'multi',
        profile,
        allowNetwork: false,
        preferCache: true,
      );
      final read = offline(candidate);
      finish.complete();
      await expectLater(update, throwsA(isA<FileSystemException>()));
      expect((await read).paths, isEmpty);
      expect((await offline(original)).paths, saved.paths);
      expect(folder.listSync().map((item) => item.path).toSet(), files);
    },
  );

  test(
    'rejected inline rules leave the active file and reused content intact',
    () async {
      final service = serviceWith(
        MockClient((_) async => http.Response('', 404)),
      );
      addTearDown(service.dispose);
      const profile = '''
rule-providers:
  local: {type: inline, behavior: domain, payload: [active.test]}
''';
      final active = await service.prepare('inline', profile);
      final file = File(active.paths['local']!);
      final installed = file.parent
          .listSync()
          .map((entry) => entry.path)
          .toSet();
      final cached = await service.prepare(
        'inline',
        profile,
        preferCache: true,
      );
      expect(cached.paths, active.paths);
      expect(cached.states.single.updatedAt, active.states.single.updatedAt);
      for (final value in ['active.test', 'candidate.test']) {
        await expectLater(
          service.prepare(
            'inline',
            profile.replaceFirst('active.test', value),
            validate: (_) async => throw const FormatException('rejected'),
          ),
          throwsFormatException,
        );
        expect(await file.readAsLines(), ['full:active.test']);
        expect(
          file.parent.listSync().map((entry) => entry.path).toSet(),
          installed,
        );
      }
    },
  );

  test(
    'damaged cache cannot satisfy offline start or conditional refresh',
    () async {
      var requests = 0;
      final service = serviceWith(
        MockClient((request) async {
          requests++;
          expect(request.headers['If-None-Match'], isNull);
          return http.Response('safe.test', 200, headers: {'etag': '"v1"'});
        }),
      );
      addTearDown(service.dispose);
      final initial = await service.prepare('damaged', httpProfile());
      final file = File(initial.paths['reject']!);
      final original = await file.readAsString();
      await file.writeAsString(original.replaceFirst('safe', 'fake'));
      final offline = await service.prepare(
        'damaged',
        httpProfile(),
        preferCache: true,
        allowNetwork: false,
      );
      expect(offline.paths, isEmpty);
      expect(requests, 1);
      final repaired = await service.prepare(
        'damaged',
        httpProfile(),
        preferCache: true,
      );
      expect(repaired.paths, initial.paths);
      expect(await file.readAsString(), original);
      expect(requests, 2);
    },
  );

  test(
    'same-content repairs stay private until validation and save both succeed',
    () async {
      final service = serviceWith(
        MockClient((request) async {
          expect(request.headers['If-None-Match'], isNull);
          return http.Response('safe.test', 200, headers: {'etag': 'good'});
        }),
      );
      final reader = serviceWith(MockClient((_) async => fail('offline')));
      addTearDown(service.dispose);
      addTearDown(reader.dispose);
      final profile = httpProfile();
      var accepted = await service.prepare('repair', profile);
      Future<RuleProviderReport> offline() => reader.prepare(
        'repair',
        profile,
        preferCache: true,
        allowNetwork: false,
      );
      for (final missing in [false, true]) {
        final active = File(accepted.paths['reject']!);
        final meta = File('${active.parent.path}/reject.meta.json');
        final before = await meta.readAsString();
        if (missing) {
          await active.delete();
        } else {
          await active.writeAsString('full:damaged.test\n');
        }
        for (final failAt in ['validate', 'save', 'accept']) {
          late File replacement;
          final repair = service.prepare(
            'repair',
            profile,
            preferCache: true,
            validateUpdatesOnly: true,
            validate: (candidate) async {
              replacement = File(candidate.paths['reject']!);
              expect(replacement.path, isNot(active.path));
              expect(await replacement.readAsLines(), ['full:safe.test']);
              expect((await offline()).paths, isEmpty);
              if (failAt == 'validate') throw StateError('rejected');
            },
            persist: () async {
              if (failAt == 'save') throw StateError('cannot save');
            },
          );
          if (failAt != 'accept') {
            await expectLater(repair, throwsStateError);
            expect(await meta.readAsString(), before);
            expect(await replacement.exists(), isFalse);
            expect((await offline()).paths, isEmpty);
            expect(await active.exists(), !missing);
          } else {
            accepted = await repair;
            expect((await offline()).paths, accepted.paths);
            expect(accepted.paths['reject'], replacement.path);
          }
        }
      }
    },
  );

  for (final status in [304, 503]) {
    test('HTTP $status cannot reuse a cache damaged during refresh', () async {
      File? target;
      final service = serviceWith(
        MockClient((request) async {
          if (target == null) {
            return http.Response('safe.test', 200, headers: {'etag': 'v1'});
          }
          expect(request.headers['If-None-Match'], 'v1');
          await target.writeAsString('full:changed.test\n');
          return http.Response('', status);
        }),
      );
      addTearDown(service.dispose);
      final first = await service.prepare('during', httpProfile());
      target = File(first.paths['reject']!);
      final refresh = await service.prepare(
        'during',
        httpProfile(),
        force: true,
      );
      expect(refresh.paths, isEmpty);
      expect(refresh.failed.single.error, contains('$status'));
    });
  }

  test('a multiline scalar cannot add a second compiled domain rule', () async {
    var calls = 0;
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          calls++ == 0
              ? 'safe.test'
              : jsonEncode({
                  'payload': ['keyword:safe\n+.other.test'],
                }),
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final first = await service.prepare('scalar', httpProfile());
    final next = await service.prepare('scalar', httpProfile(), force: true);
    expect(next.paths, first.paths);
    expect(next.states.single.error, contains('invalid control character'));
    expect(await File(next.paths['reject']!).readAsLines(), ['full:safe.test']);
  });

  test(
    'a complex scalar after the first read keeps all YAML rules in order',
    () async {
      const count = 1000;
      final prefix = StringBuffer('payload:\n');
      for (var i = 0; i < count; i++) {
        prefix.writeln('  - node-$i.example');
      }
      const escaped = r'  - "final\u002Eexample"';
      var body = '$prefix$escaped\n';
      final service = serviceWith(
        MockClient((_) async => http.Response(body, 200)),
      );
      addTearDown(service.dispose);
      final profile = httpProfile();
      final first = await service.prepare('large-yaml', profile);
      expect(first.entryCount, count + 1);
      final file = File(first.paths['reject']!);
      expect(await file.readAsLines(), [
        for (var i = 0; i < count; i++) 'full:node-$i.example',
        'full:final.example',
      ]);

      body = '$prefix  - https://invalid.example\n';
      final rejected = await service.prepare(
        'large-yaml',
        profile,
        force: true,
      );
      expect(rejected.states.single.error, contains('incomplete rule set'));
      expect(rejected.paths, first.paths);
    },
  );

  test('old classical caches cannot bypass updated validation', () async {
    var calls = 0;
    final service = serviceWith(
      MockClient((request) async {
        calls++;
        if (calls > 1) {
          expect(request.headers.containsKey('if-none-match'), false);
          return http.Response('unavailable', 503);
        }
        return http.Response(
          'SRC-IP-CIDR,192.0.2.0/24\n',
          200,
          headers: {'etag': 'old'},
        );
      }),
    );
    addTearDown(service.dispose);
    final profile = httpProfile(behavior: 'classical');
    final initial = await service.prepare('legacy-classical', profile);
    expect(initial.states.single.ready, true);
    final meta = File(
      '${File(initial.paths['reject']!).parent.path}/reject.meta.json',
    );
    final stored =
        jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
    stored.remove('classicalValidationVersion');
    await meta.writeAsString(jsonEncode(stored));
    final offline = await service.prepare(
      'legacy-classical',
      profile,
      allowNetwork: false,
    );
    expect(offline.paths, isEmpty);
    final failedRefresh = await service.prepare('legacy-classical', profile);
    expect(failedRefresh.paths, isEmpty);
    expect(failedRefresh.states.single.ready, false);
    expect(calls, 2);
  });

  test('validated classical cache survives an invalid refresh', () async {
    var calls = 0;
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          calls++ == 0
              ? 'SRC-IP-CIDR,192.0.2.0/24\n'
              : 'IP-CIDR,192.0.2.0/24,src,REJECT\n',
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final profile = httpProfile(behavior: 'classical');
    final first = await service.prepare('classical-refresh', profile);
    final refreshed = await service.prepare(
      'classical-refresh',
      profile,
      force: true,
    );
    expect(first.paths, isNotEmpty);
    expect(refreshed.paths, first.paths);
    expect(refreshed.states.single.error, contains('incomplete rule set'));
  });

  test(
    'a slow provider leaves two download slots available and preserves order',
    () async {
      final last = Completer<void>();
      var active = 0;
      var peak = 0;
      final service = serviceWith(
        MockClient((request) async {
          active++;
          if (active > peak) peak = active;
          final name = request.url.pathSegments.last;
          if (name == 'p0') {
            await last.future.timeout(const Duration(seconds: 5));
          }
          if (name == 'p6') last.complete();
          active--;
          return http.Response('$name.test\n', 200);
        }),
      );
      addTearDown(service.dispose);
      final names = List.generate(7, (i) => 'p$i');
      final report = await service.prepare(
        'overlap',
        jsonEncode({
          'rule-providers': {
            for (final name in names)
              name: {
                'type': 'http',
                'behavior': 'domain',
                'url': 'https://rules.test/$name',
              },
          },
        }),
      );
      expect(report.paths.keys, names);
      expect(report.states.map((s) => s.name), names);
      expect(peak, lessThanOrEqualTo(3));
    },
  );

  test('large classical YAML keeps conditions and regex quantifiers intact', () async {
    const count = 100000;
    final source = File('${sandbox.path}/large.yaml');
    final sink = source.openWrite()..writeln('payload:');
    for (var i = 0; i < count; i++) {
      sink.writeln('    - DOMAIN,node-$i.test');
      if (i % 2048 == 0) await sink.flush();
    }
    const last =
        r'AND,((NETWORK,tcp),(DST-PORT,80/443/8000-8099),(NOT,((DOMAIN-REGEX,^cdn[0-9]{1,3}\.test$))))';
    sink.writeln("    - '$last'");
    await sink.close();
    final service = RuleProviderService(storageRoot: () async => support);
    addTearDown(service.dispose);
    final report = await service.prepare(
      'large-classical',
      fileProfile(source.path.replaceAll('\\', '/'), behavior: 'classical'),
      allowLocalFiles: true,
    );
    expect(report.entryCount, count + 1);
    final file = File(report.paths.values.single);
    final lines = file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    expect(await lines.last, last);
  });

  test('classical providers retain per-entry address lookup flags', () async {
    const lines =
        'IP-CIDR,192.0.2.0/24,no-resolve\n'
        'IP-CIDR,192.0.2.0/24,src\n'
        'IP-CIDR6,2001:db8::/32,no-resolve\nIP-ASN,64512,no-resolve\nIP-ASN,4294967295\n';
    final service = serviceWith(
      MockClient((_) async => http.Response(lines, 200)),
    );
    addTearDown(service.dispose);
    final report = await service.prepare(
      'classical-asn',
      httpProfile(behavior: 'classical'),
    );
    expect(await File(report.paths.values.single).readAsString(), lines);
  });

  for (final entry in [
    'IP-CIDR,192.0.2.0/24,src,src',
    'IP-CIDR6,2001:db8::/32,src,no-resolve,DIRECT',
    'AND,((IP-ASN,64512),(NETWORK,udp))',
    'IP-CIDR,192.0.2.0/24,no-resolve,no-resolve',
    'IP-ASN,4294967296,no-resolve',
    'IP-ASN,0',
    'IP-ASN,0x80',
    'IP-ASN,64512,src',
    'DOMAIN,video.test,unexpected',
    'NOT,((NETWORK,tcp),(DOMAIN,invalid.test))',
    'OR,((NETWORK,udp),(DST-PORT,65536))',
    'AND,((NETWORK,tcp),(DOMAIN,valid.test)),DIRECT',
    'AND,((NETWORK,tcp),(UNKNOWN,test))',
    'DST-PORT,443//80',
    'SRC-PORT,8080-80',
    'PROTOCOL,invalid',
    'HOSTNAME-TYPE,IPv9',
    'PROCESS-NAME,client.exe,REJECT',
    '${'NOT,((' * 101}NETWORK,tcp${'))' * 101}',
  ]) {
    test(
      'classical provider refuses engine-discarded fields: $entry',
      () async {
        final service = serviceWith(
          MockClient(
            (_) async => http.Response(
              'payload:\n  - DOMAIN,safe.test\n  - $entry\n',
              200,
            ),
          ),
        );
        addTearDown(service.dispose);
        final report = await service.prepare(
          'classical-flags',
          httpProfile(behavior: 'classical'),
        );
        expect(report.states.single.ready, false);
        expect(report.paths, isEmpty);
      },
    );
  }

  test('unwraps a YAML payload into the line format the engine parses', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response(
        'payload:\n'
        '  - "+.google.com"\n'
        '  - "full:example.org"\n'
        '  - "keyword:doubleclick"\n',
        200,
        headers: {'etag': 'W/"v1"'},
      );
    });

    final report = await serviceWith(client)
        .prepare('profile-1', httpProfile());

    expect(report.states, hasLength(1));
    final state = report.states.single;
    expect(state.ready, isTrue, reason: state.error ?? '');
    expect(state.entries, 3);

    final lines = File(state.path!).readAsStringSync().split('\n');
    expect(lines.first, '+.google.com');
    expect(lines, contains('full:example.org'));
    expect(lines, contains('keyword:doubleclick'));

    final metaFile = File(
      '${File(state.path!).parent.path}${Platform.pathSeparator}reject.meta.json',
    );
    final meta =
        jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
    expect(meta['etag'], 'W/"v1"');
    expect(requested, hasLength(1));
  });

  test('keeps plain line lists and removes only comments', () async {
    final client = MockClient((request) async {
      return http.Response(
        '# comment\n'
        '10.0.0.0/8\n'
        '// another comment\n'
        '192.168.0.0/16\n',
        200,
      );
    });

    final report = await serviceWith(client)
        .prepare('profile-1', httpProfile(behavior: 'ipcidr'));

    final state = report.states.single;
    expect(state.ready, isTrue, reason: state.error ?? '');
    expect(state.entries, 2);
    expect(state.skipped, 0);
    expect(
      File(state.path!).readAsStringSync(),
      '10.0.0.0/8\n192.168.0.0/16\n',
    );
  });

  test('domain labels retain exact, suffix and wildcard semantics', () async {
    final longest = '${'a' * 63}.example';
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          '$longest\n_A.b-1.test.\n+.local.test.\nfull:other.test.\n*.test\n',
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final report = await service.prepare('labels', httpProfile());
    expect(await File(report.paths['reject']!).readAsLines(), [
      'full:$longest',
      'full:_A.b-1.test',
      '+.local.test',
      'full:other.test',
      r'regexp:^[^.]+\.test$',
    ]);
  });

  test('partial refresh keeps the complete previous set', () async {
    var calls = 0;
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          calls++ == 0 ? '10.0.0.0/8\n' : '192.168.0.0/16\ninvalid-cidr\n',
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final first = await service.prepare(
      'partial',
      httpProfile(behavior: 'ipcidr'),
    );
    final second = await service.prepare(
      'partial',
      httpProfile(behavior: 'ipcidr'),
      force: true,
    );
    expect(second.paths, first.paths);
    expect(second.states.single.error, contains('incomplete rule set'));
    expect(File(second.paths['reject']!).readAsStringSync(), '10.0.0.0/8\n');
  });

  for (final invalid in [
    '<html>error</html>',
    'full:',
    '+.',
    'a..example',
    'full:*.example',
    'prefix*.example',
    '*x.example',
    '+.-a.example',
    'a-.example.',
    '${'a' * 64}.example',
    'https://example.com',
  ]) {
    test(
      'invalid domain payload cannot replace the last good set: $invalid',
      () async {
        var calls = 0;
        final service = serviceWith(
          MockClient(
            (_) async => http.Response(
              calls++ == 0 ? 'safe.example\n' : 'new.example\n$invalid\n',
              200,
            ),
          ),
        );
        addTearDown(service.dispose);
        final first = await service.prepare('domain', httpProfile());
        final second = await service.prepare(
          'domain',
          httpProfile(),
          force: true,
        );
        expect(second.paths, first.paths);
        expect(second.states.single.error, contains('incomplete rule set'));
      },
    );
  }

  test(
    'legacy partial caches are not reused as complete routing data',
    () async {
      final service = serviceWith(
        MockClient((_) async => http.Response('safe.example\n', 200)),
      );
      addTearDown(service.dispose);
      final first = await service.prepare('legacy-partial', httpProfile());
      final metadata = File(
        '${File(first.paths['reject']!).parent.path}/reject.meta.json',
      );
      final stored =
          jsonDecode(await metadata.readAsString()) as Map<String, dynamic>;
      stored['skipped'] = 1;
      await metadata.writeAsString(jsonEncode(stored));
      final offline = await service.prepare(
        'legacy-partial',
        httpProfile(),
        allowNetwork: false,
      );
      expect(offline.paths, isEmpty);
      expect(offline.states.single.ready, false);
    },
  );

  test(
    'stored subscriptions cannot read local rules even on cache hits',
    () async {
      final manual = File('${sandbox.path}/manual.txt')
        ..writeAsStringSync('198.18.0.0/15\n');
      final service = serviceWith(
        MockClient((_) async => fail('unexpected request')),
      );
      addTearDown(service.dispose);
      final source = fileProfile(manual.path.replaceAll(r'\', '/'));
      final trusted = await service.prepare(
        'stored',
        source,
        allowLocalFiles: true,
      );
      expect(trusted.paths, contains('manual'));
      for (final preferCache in [true, false]) {
        await expectLater(
          service.prepare(
            'stored',
            source,
            preferCache: preferCache,
            allowNetwork: false,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(contains('manual.txt')),
            ),
          ),
        );
      }
    },
  );

  test('transport diagnostics omit signed provider addresses', () async {
    const marker = 'fixture-query-value';
    final service = serviceWith(
      MockClient(
        (request) async => throw http.ClientException('private', request.url),
      ),
    );
    addTearDown(service.dispose);
    final report = await service.prepare('network', '''
rule-providers:
  remote: {type: http, url: 'https://rules.example/list?key=$marker'}
''');
    final state = report.states.single;
    expect(state.ready, isFalse);
    expect(state.error, isNot(contains(marker)));
    expect(state.error, isNot(contains('private')));
  });

  test('copies a local provider into the cache', () async {
    final manual = File('${sandbox.path}${Platform.pathSeparator}manual.txt')
      ..writeAsStringSync('198.18.0.0/15\n');

    final report =
        await serviceWith(
          MockClient((request) async => http.Response('unused', 404)),
        ).prepare(
          'profile-1',
          fileProfile(manual.path.replaceAll(r'\', '/')),
          allowLocalFiles: true,
        );

    final state = report.states.single;
    expect(state.ready, isTrue, reason: state.error ?? '');
    expect(state.entries, 1);
    expect(File(state.path!).readAsStringSync(), '198.18.0.0/15\n');
  });

  test(
    'local staging preserves the signature, full blocks and short tail',
    () async {
      final file = File('${sandbox.path}/local.rules');
      final bytes = Uint8List((128 << 10) + 17)..setAll(0, [83, 82, 83, 1]);
      for (var i = 4; i < bytes.length; i++) {
        bytes[i] = i % 251;
      }
      await file.writeAsBytes(bytes);
      var validations = 0;
      final service = RuleProviderService(
        storageRoot: () async => support,
        srsValidator: ({required bytes, required behavior}) async {
          expect(behavior, 'domain');
          expect(bytes, await file.readAsBytes());
          validations++;
          return 7;
        },
      );
      addTearDown(service.dispose);
      final profile = fileProfile(
        file.path.replaceAll(r'\', '/'),
        behavior: 'domain',
      );
      final report = await service.prepare(
        'blocks',
        profile,
        allowLocalFiles: true,
      );
      expect(report.entryCount, 7);
      expect(validations, 1);
      final copy = File(report.paths['manual']!);
      expect(
        copy.path,
        endsWith('.${sha256.convert(bytes).toString().substring(0, 16)}.rules'),
      );
      expect(await copy.readAsBytes(), bytes);
      await file.delete();
      expect(
        (await service.prepare('blocks', profile, allowLocalFiles: true)).paths,
        report.paths,
      );
      final handle = await copy.open(mode: FileMode.append);
      try {
        await handle.truncate(32 * 1024 * 1024 + 1);
      } finally {
        await handle.close();
      }
      expect(
        (await service.prepare('blocks', profile, allowLocalFiles: true)).paths,
        isEmpty,
      );
    },
  );

  test(
    'startup can recover verified local rules after a rejected file change',
    () async {
      final source = File('${sandbox.path}/local.rules')
        ..writeAsStringSync('192.0.2.0/24\n');
      final service = serviceWith(
        MockClient((_) async => fail('unexpected download')),
      );
      addTearDown(service.dispose);
      final profile = fileProfile(source.path.replaceAll(r'\', '/'));
      final initial = await service.prepare(
        'file',
        profile,
        allowLocalFiles: true,
      );
      final original = initial.paths['manual']!;
      final warnings = <String>[];
      final attempts = <String>[];
      var acceptCache = true;
      Future<RuleProviderReport> start({bool force = false}) => service.prepare(
        'file',
        profile,
        allowLocalFiles: true,
        allowNetwork: false,
        preferCache: true,
        force: force,
        onWarning: warnings.add,
        validateUpdatesOnly: true,
        validate: (candidate) async {
          final path = candidate.paths['manual']!;
          attempts.add(path);
          if (path != original || !acceptCache) throw StateError('rejected');
        },
      );
      expect((await start()).paths, initial.paths);
      expect(attempts, isEmpty);
      await source.writeAsString('198.51.100.0/24\n');
      for (var i = 0; i < 2; i++) {
        expect((await start()).paths, initial.paths);
        expect(attempts.last, original);
        expect(await File(attempts.first).exists(), isFalse);
      }
      expect(warnings, hasLength(2));
      await expectLater(start(force: true), throwsStateError);
      expect(attempts, hasLength(5));
      acceptCache = false;
      await expectLater(start(), throwsStateError);
      expect(attempts, hasLength(7));
      expect(await File(original).readAsString(), '192.0.2.0/24\n');
      await File(original).writeAsString('203.0.113.0/24\n');
      acceptCache = true;
      await expectLater(start(), throwsStateError);
      expect(attempts, hasLength(8));
      expect(warnings, hasLength(2));
    },
  );

  test('upgrade reindexes the previous domain payload while offline', () async {
    const raw =
        'exact.example\n+.suffix.example\n*.wild.example\n.sub.example\n';
    final service = serviceWith(
      MockClient((_) async => http.Response(raw, 200)),
    );
    addTearDown(service.dispose);
    final profile = httpProfile();
    final first = await service.prepare('legacy', profile);
    final directory = File(first.paths['reject']!).parent;
    final previous = File('${directory.path}/legacy.rules')
      ..writeAsStringSync(raw);
    final meta = File('${directory.path}/reject.meta.json');
    final old = jsonDecode(await meta.readAsString()) as Map;
    old.remove('domainPatternVersion');
    old.remove('format');
    old['path'] = previous.path;
    await meta.writeAsString(jsonEncode(old));
    final updated = await service.prepare(
      'legacy',
      profile,
      allowNetwork: false,
    );
    final entries = await File(updated.paths['reject']!).readAsLines();
    expect(entries.take(2), ['full:exact.example', '+.suffix.example']);
    final wild = RegExp(entries[2].substring('regexp:'.length));
    expect(wild.hasMatch('a.wild.example'), true);
    expect(wild.hasMatch('a.b.wild.example'), false);
    final sub = RegExp(entries[3].substring('regexp:'.length));
    expect(sub.hasMatch('a.b.sub.example'), true);
    expect(sub.hasMatch('sub.example'), false);
  });

  test('an old cache cannot introduce an extra compiled rule', () async {
    final service = serviceWith(
      MockClient((_) async => http.Response('full:example.com.\n', 200)),
    );
    addTearDown(service.dispose);
    final profile = httpProfile();
    final first = await service.prepare('entry-count', profile);
    final cached = File(first.paths['reject']!);
    expect(await cached.readAsLines(), ['full:example.com']);
    final previous = File('${cached.parent.path}/old.rules');
    await previous.writeAsString('keyword:example\n+.unexpected.test\n');
    final meta = File('${cached.parent.path}/reject.meta.json');
    final values = jsonDecode(await meta.readAsString()) as Map;
    values['path'] = previous.path;
    values['domainPatternVersion'] = 1;
    await meta.writeAsString(jsonEncode(values));
    final offline = await service.prepare(
      'entry-count',
      profile,
      allowNetwork: false,
    );
    expect(offline.paths, isEmpty);
  });

  test('does not re-download a provider before its interval elapses', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response('payload:\n  - example.com\n', 200);
    });

    final service = serviceWith(client);
    await service.prepare('profile-1', httpProfile());
    expect(calls, 1);

    await service.prepare('profile-1', httpProfile());
    expect(calls, 1, reason: 'interval has not elapsed yet');

    await service.prepare('profile-1', httpProfile(), force: true);
    expect(calls, 2);
  });

  test(
    'startup can reuse an overdue rule set and maintenance updates it daily',
    () async {
      var requests = 0;
      final service = serviceWith(
        MockClient((_) async {
          requests++;
          return http.Response('example.com', 200);
        }),
      );
      final profile = httpProfile().replaceFirst('86400', '604800');
      final initial = await service.prepare('daily', profile);
      final metadata = File(
        '${File(initial.paths['reject']!).parent.path}/reject.meta.json',
      );
      final saved = jsonDecode(await metadata.readAsString()) as Map;
      saved['updatedAt'] = DateTime.now()
          .subtract(const Duration(days: 2))
          .toIso8601String();
      await metadata.writeAsString(jsonEncode(saved));

      final cached = await service.prepare('daily', profile, preferCache: true);
      expect(cached.paths, initial.paths);
      expect(requests, 1);
      await service.prepare('daily', profile);
      expect(requests, 2);
    },
  );

  test('invalid cache metadata is isolated and can be refreshed', () async {
    var requests = 0;
    final service = serviceWith(
      MockClient((request) async {
        requests++;
        expect(request.headers['if-none-match'], isNull);
        return http.Response('host.test', 200, headers: {'etag': 'cached'});
      }),
    );
    addTearDown(service.dispose);
    const profile = '''
rule-providers:
  remote: {type: http, behavior: domain, url: https://example.test/rules}
  local: {type: inline, behavior: domain, payload: [local.test]}
''';
    final first = await service.prepare('metadata', profile);
    final directory = File(first.paths['remote']!).parent;
    final file = File('${directory.path}/remote.meta.json');
    final original = jsonDecode(await file.readAsString()) as Map;
    final outside = File('${sandbox.path}/remote.0123456789abcdef.rules');
    await outside.writeAsString('full:outside.test\n');
    final corruptFields = [
      {'entries': '1'},
      {'skipped': 0.0},
      {'path': []},
      {'path': outside.path},
      {'path': first.paths['local']!},
      {'updatedAt': false},
      {'etag': 7},
      {'lastModified': {}},
    ];
    for (final invalid in corruptFields) {
      await file.writeAsString(jsonEncode({...original, ...invalid}));
      final offline = await service.prepare(
        'metadata',
        profile,
        allowNetwork: false,
      );
      expect(offline.paths.keys, ['local'], reason: '$invalid');
      final repaired = await service.prepare('metadata', profile);
      expect(repaired.paths, first.paths);
    }
    expect(requests, 1 + corruptFields.length);
  });

  test('deleting a profile waits for its active refresh', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final service = serviceWith(
      MockClient((_) {
        started.complete();
        return response.future;
      }),
    );
    addTearDown(service.dispose);
    final refresh = service.prepare('removed', httpProfile());
    await started.future;
    final removal = service.forgetProfile('removed');
    response.complete(http.Response('host.test', 200));
    final report = await refresh;
    await removal;
    expect(report.states.single.ready, true);
    expect(await File(report.paths['reject']!).parent.exists(), false);
  });

  test('reuses the cached copy when the refresh fails', () async {
    var fail = false;
    final client = MockClient((request) async {
      if (fail) {
        return http.Response('upstream unavailable', 502);
      }
      return http.Response('payload:\n  - example.com\n', 200);
    });

    final service = serviceWith(client);
    final first = await service.prepare('profile-1', httpProfile());
    final cached = first.paths['reject'];
    expect(cached, isNotNull);

    fail = true;
    final second = await service.prepare(
      'profile-1',
      httpProfile(),
      force: true,
    );
    final state = second.states.single;
    expect(state.path, cached, reason: 'the last good copy stays in use');
    expect(state.error, contains('502'));
  });

  test(
    'reports a provider that never downloaded instead of inventing one',
    () async {
      final client = MockClient((request) async => http.Response('nope', 404));

      final report = await serviceWith(client)
          .prepare('profile-1', httpProfile());

      final state = report.states.single;
      expect(state.ready, isFalse);
      expect(report.paths.containsKey('reject'), isFalse);
      expect(report.failed, hasLength(1));
    },
  );

  test('refuses non-TLS sources', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response('payload: []', 200);
    });

    final report = await serviceWith(client).prepare(
      'profile-1',
      httpProfile(url: 'http://rules.example.com/reject.yaml'),
    );

    final state = report.states.single;
    expect(state.ready, isFalse);
    expect(state.error, contains('HTTPS'));
    expect(calls, 0);
  });

  test('reuses an unmodified rule set after a 304 response', () async {
    final client = MockClient((request) async {
      if (request.headers['If-None-Match'] != null) {
        return http.Response('', 304);
      }
      return http.Response(
        'payload:\n  - example.com\n',
        200,
        headers: {'etag': 'W/"v2"'},
      );
    });

    final service = serviceWith(client);
    final first = await service.prepare('profile-1', httpProfile());
    final second = await service.prepare(
      'profile-1',
      httpProfile(),
      force: true,
    );

    expect(second.paths['reject'], first.paths['reject']);
    expect(second.states.single.updatedAt, isNotNull);
  });

  test('parse keeps well-formed specs and reports malformed ones', () {
    final warnings = <String>[];
    final specs = RuleProviderSpec.parse({
      'ok': {'type': 'http', 'behavior': 'domain', 'url': 'https://a/b'},
      'bad-type': {'type': 'inline', 'behavior': 'domain'},
      'bad-behavior': {
        'type': 'http',
        'behavior': 'geosite',
        'url': 'https://a/b',
      },
      'no-url': {'type': 'http', 'behavior': 'domain'},
      'tiny-interval': {
        'type': 'http',
        'behavior': 'domain',
        'url': 'https://a/b',
        'interval': 10,
      },
    }, onWarning: warnings.add);

    expect(specs.map((spec) => spec.name), contains('ok'));
    expect(specs.map((spec) => spec.name), contains('tiny-interval'));
    expect(
      specs.firstWhere((spec) => spec.name == 'tiny-interval').intervalSeconds,
      60,
    );
    expect(specs, hasLength(2));
    expect(warnings, hasLength(4));
  });

  test(
    'MRS validation follows bytes and behavior and repairs damaged files',
    () async {
      var payload = [0x28, 0xb5, 0x2f, 0xfd, 1];
      final validations = <(String, int)>[];
      final service = RuleProviderService(
        client: MockClient((_) async => http.Response.bytes(payload, 200)),
        storageRoot: () async => support,
        mrsValidator: ({required bytes, required behavior}) async {
          validations.add((behavior, bytes.last));
          return behavior == 'domain' ? 7 : 3;
        },
      );
      addTearDown(service.dispose);
      final profile = httpProfile(url: 'https://rules.example.com/list');
      final first = await service.prepare('mrs', profile);
      expect(first.entryCount, 7);
      final cached = File(first.paths['reject']!);
      await cached.writeAsBytes([...payload.take(4), 9]);
      final repaired = await service.prepare('mrs', profile, force: true);
      expect(repaired.states.single.error, isNull);
      expect(repaired.paths, first.paths);
      expect(await cached.readAsBytes(), payload);
      expect(validations, [('domain', 1)]);
      payload = [...payload.take(4), 2];
      final changed = await service.prepare('mrs', profile, force: true);
      expect(changed.paths, isNot(first.paths));
      final cidr = await service.prepare(
        'addresses',
        httpProfile(
          url: 'https://rules.example.com/list.mrs',
          behavior: 'ipcidr',
        ),
      );
      expect(cidr.entryCount, 3);
      expect(validations, [('domain', 1), ('domain', 2), ('ipcidr', 2)]);
    },
  );

  test(
    'failed MRS validations are retried and concurrent copies share success',
    () async {
      var calls = 0;
      final service = RuleProviderService(
        client: MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
        storageRoot: () async => support,
        mrsValidator: ({required bytes, required behavior}) async =>
            switch (++calls) {
              1 => throw StateError('native validation failed'),
              2 => 0,
              3 => (1 << 21) + 1,
              _ => 17,
            },
      );
      addTearDown(service.dispose);
      final profile = httpProfile(url: 'https://rules.example.com/a.mrs');
      for (var i = 0; i < 3; i++) {
        final rejected = await service.prepare('invalid', profile, force: true);
        expect(rejected.paths, isEmpty);
        expect(rejected.states.single.error, isNotNull);
      }
      final copies = await service.prepare('copies', '''
rule-providers:
  a: {type: http, url: https://rules.example.com/a.mrs, behavior: domain}
  b: {type: http, url: https://rules.example.com/b.mrs, behavior: domain}
''');
      expect(copies.paths, hasLength(2));
      expect(copies.entryCount, 34);
      expect(calls, 4);
    },
  );

  test('MRS providers are recognised by format and extension', () {
    final warnings = <String>[];
    final specs = RuleProviderSpec.parse({
      // Declared explicitly...
      'declared': {
        'type': 'http',
        'behavior': 'domain',
        'url': 'https://a/b',
        'format': 'mrs',
      },
      // ...and by the extension alone, which is how most profiles write it.
      'by-extension': {
        'type': 'http',
        'behavior': 'domain',
        'url': 'https://cdn.example.com/geosite/cn.mrs',
      },
      'text-is-fine': {
        'type': 'http',
        'behavior': 'domain',
        'url': 'https://cdn.example.com/geosite/cn.txt',
        'format': 'text',
      },
      'unknown-format': {
        'type': 'http',
        'behavior': 'domain',
        'url': 'https://a/b',
        'format': 'sing-box',
      },
    }, onWarning: warnings.add);

    expect(specs.map((spec) => spec.name), contains('text-is-fine'));
    expect(specs.where((spec) => spec.format == 'mrs'), hasLength(2));
    expect(specs, hasLength(3));
    expect(warnings.join('\n'), contains('sing-box'));
  });

  test(
    'a binary payload that arrives anyway is reported, not written',
    () async {
      // A packed rule set that did not announce itself (no `format`, no .mrs
      // in the URL): the raw bytes are a NUL-bearing blob. The service must
      // report it instead of writing a file of mojibake that matches nothing.
      final file = File('${sandbox.path}/packed.rules');
      file.writeAsBytesSync(<int>[0x4D, 0x52, 0x53, 0x00, 0x01, 0x80, 0xFF]);

      final report =
          await serviceWith(
            MockClient((request) async => http.Response('unused', 500)),
          ).prepare(
            'profile-1',
            fileProfile(file.path.replaceAll(r'\', '/'), behavior: 'domain'),
            allowLocalFiles: true,
          );

      final state = report.states.single;
      expect(state.ready, isFalse);
      expect(state.entries, 0);
      expect(state.error, contains('binary'));
      expect(report.paths, isEmpty);
    },
  );
  test(
    'changing a source URL invalidates fresh cache and conditional headers',
    () async {
      final requests = <http.Request>[];
      final service = serviceWith(
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            'payload: ["${request.url.host}"]',
            200,
            headers: {'etag': 'old-source'},
          );
        }),
      );
      await service.prepare('source-change', httpProfile());
      final report = await service.prepare(
        'source-change',
        httpProfile(url: 'https://new.example/rules'),
      );
      expect(requests, hasLength(2));
      expect(requests.last.headers.containsKey('if-none-match'), isFalse);
      expect(
        File(report.paths['reject']!).readAsStringSync(),
        contains('new.example'),
      );
    },
  );

  test(
    'invalid refresh retains the previous usable rules and reports failure',
    () async {
      var request = 0;
      final service = serviceWith(
        MockClient(
          (_) async => http.Response(
            request++ == 0 ? 'payload: ["safe.example"]' : 'payload: []',
            200,
          ),
        ),
      );
      final before = await service.prepare('last-good', httpProfile());
      final after = await service.prepare(
        'last-good',
        httpProfile(),
        force: true,
      );
      expect(after.paths, before.paths);
      expect(after.states.single.error, contains('no usable rules'));
      expect(File(before.paths['reject']!).existsSync(), isTrue);
    },
  );

  test(
    'HTTPS downgrade is refused before sending an insecure request',
    () async {
      var requests = 0;
      final service = serviceWith(
        MockClient((request) async {
          requests++;
          return http.Response(
            '',
            302,
            headers: {'location': 'http://unsafe.example/rules'},
          );
        }),
      );
      final report = await service.prepare('redirect', httpProfile());
      expect(requests, 1);
      expect(report.states.single.ready, isFalse);
      expect(report.states.single.error, contains('HTTPS'));
    },
  );

  for (final invalid in [
    'payload: ["unfinished"',
    'payload: {domain: example.com}',
    'payload: [true, 123]',
    'payload: [{domain: example.com}]',
    'payload: [""]',
    '["example.com"]',
  ]) {
    test('malformed structured refresh preserves cache: $invalid', () async {
      var calls = 0;
      final service = serviceWith(
        MockClient(
          (_) async => http.Response(
            calls++ == 0 ? 'payload: ["safe.example"]' : invalid,
            200,
          ),
        ),
      );
      addTearDown(service.dispose);
      final before = await service.prepare('structured', httpProfile());
      final after = await service.prepare(
        'structured',
        httpProfile(),
        force: true,
      );
      expect(after.paths, before.paths);
      expect(after.states.single.error, contains('payload'));
      expect(
        File(after.paths['reject']!).readAsStringSync(),
        'full:safe.example\n',
      );
    });
  }

  test('complex YAML replaces the staged streaming prefix', () async {
    final names = List.generate(4000, (i) => 'node-$i.example.org');
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          "payload:\n${names.map((name) => "  - '$name'\n").join()}"
          "  - &host 'second.example.org'\n  - *host\n",
          200,
        ),
      ),
    );
    final report = await service.prepare('yaml-prefix', httpProfile());
    expect(report.entryCount, names.length + 2);
    expect(await File(report.paths.values.single).readAsLines(), [
      ...names.map((name) => 'full:$name'),
      'full:second.example.org',
      'full:second.example.org',
    ]);
  });

  test('long comment headers do not hide a YAML payload', () async {
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          '${'# provider metadata\n' * 300}payload:\n  - "+.bilibili.com"\n',
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final report = await service.prepare('header', httpProfile());
    expect(report.states.single.entries, 1);
    expect(
      File(report.paths['reject']!).readAsStringSync(),
      '+.bilibili.com\n',
    );
  });

  test('validates CIDR addresses and prefix lengths before caching', () async {
    final service = serviceWith(
      MockClient(
        (_) async => http.Response(
          'payload:\n'
          '  - "999.1.2.3/24"\n'
          '  - "192.168.0.0/33"\n'
          '  - "2001:db8::/129"\n'
          '  - ":::/64"\n'
          '  - "192.168.0.0/16"\n'
          '  - "2001:db8::/32"\n',
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final report = await service.prepare(
      'cidr',
      httpProfile(behavior: 'ipcidr'),
    );
    expect(report.states.single.ready, isFalse);
    expect(report.paths, isEmpty);
    expect(report.states.single.error, contains('incomplete rule set'));
    expect(report.states.single.error, contains('4 unsupported entries'));
  });

  test(
    'concurrent refreshes share the committed cache without racing files',
    () async {
      var requests = 0;
      final service = serviceWith(
        MockClient((_) async {
          requests++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return http.Response('payload: ["safe.example"]', 200);
        }),
      );
      final reports = await Future.wait([
        service.prepare('concurrent', httpProfile()),
        service.prepare('concurrent', httpProfile()),
      ]);
      expect(requests, 1);
      expect(reports.first.paths, reports.last.paths);
    },
  );

  test('profile dot segments cannot escape the rule cache directory', () async {
    final service = serviceWith(
      MockClient((_) async => http.Response('example.org', 200)),
    );
    final report = await service.prepare('..', httpProfile());
    final directory = File(report.paths['reject']!).parent;
    expect(
      directory.parent.uri.pathSegments.where((s) => s.isNotEmpty).last,
      'rule-providers',
    );
    expect(
      directory.uri.pathSegments.where((s) => s.isNotEmpty).last,
      startsWith('key_'),
    );
  });
}
