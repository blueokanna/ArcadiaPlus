import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/frb_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/qx_filter.dart';
import 'package:arcadiaplus/src/services/rule_document.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/rule_resource.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Use the same immutable fixtures as Corduit's full_static_catalog. All
// requests, including the refresh of each large provider, stay offline.
void main() {
  const native = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  final page = Platform.environment['CORDUIT_CLASH_PAGE'];
  final corpus = Platform.environment['CORDUIT_CLASH_CORPUS'];
  test('native rejection preserves QX metadata and offline routing', () async {
    await RustLib.init(externalLibrary: ExternalLibrary.open(native));
    addTearDown(RustLib.dispose);
    final directory = await Directory.systemTemp.createTemp(
      'arcadia-qx-rollback-',
    );
    addTearDown(() => directory.delete(recursive: true));
    var body = 'host-suffix,cas.*.example.org.,reject';
    var requests = 0;
    final service = RuleProviderService(
      storageRoot: () async => directory,
      client: MockClient((request) async {
        if (++requests > 1) expect(request.headers['If-None-Match'], 'v1');
        return http.Response.bytes(
          utf8.encode(body),
          200,
          headers: {'etag': 'v$requests'},
        );
      }),
    );
    addTearDown(service.dispose);
    final document = QxFilter.preview((
      text: body,
      url: 'https://rules.example.org/ads',
      interval: 86400,
      force: null,
      fallback: null,
      localOnly: false,
    )).document;
    final profile = ProfileRuleOverrides.compose((
      'rules: ["MATCH,DIRECT"]',
      document,
    ));
    Future<bool> valid(RuleProviderReport report) => core.testConfig(
      configJson: ConfigConverter.convertClashYamlToJson(
        profile,
        ruleProviderPaths: report.paths,
        requireCompleteRules: true,
      ),
    );
    var rejected = 0;
    Future<RuleProviderReport> update() => service.prepare(
      'qx',
      profile,
      force: true,
      validateUpdatesOnly: true,
      validate: (candidate) async {
        if (!await valid(candidate)) {
          rejected++;
          throw StateError('Native rule validation failed');
        }
      },
    );
    final first = await update();
    final original = File(first.paths.values.single);
    final meta = original.parent.listSync().whereType<File>().singleWhere(
      (f) => f.path.endsWith('.meta.json'),
    );
    final saved = await meta.readAsString();
    // U+023A takes two UTF-8 bytes. The engine's case-insensitive glob
    // compiler sees three per lowercase U+2C65 and enforces a 4096-byte cap.
    for (final length in [1400, 1500]) {
      body = 'host-wildcard,${'\u023a' * length}.test,reject';
      await expectLater(update(), throwsStateError);
      expect(await meta.readAsString(), saved);
      final kept = await service.prepare(
        'qx',
        profile,
        preferCache: true,
        allowNetwork: false,
      );
      expect(kept.paths, first.paths);
      expect(await valid(kept), isTrue);
      expect(
        original.parent.listSync().where((f) => f.path.endsWith('.rules')),
        hasLength(1),
      );
    }
    expect(rejected, 2);
    body = 'host,recovered.example.org,reject';
    expect((await update()).paths, isNot(first.paths));
    expect(requests, 4);
  }, skip: native.isEmpty);

  test(
    'ClashModule QX rules round-trip through the host and engine',
    () async {
      await RustLib.init(externalLibrary: ExternalLibrary.open(native));
      addTearDown(RustLib.dispose);
      final entries = RuleResource.parseIndex(await File(page!).readAsString());
      final rules = entries.where((e) => e.qx?.rewrite == false).toList();
      expect(rules, hasLength(17));
      expect(entries.where((e) => e.qx?.rewrite == true), hasLength(304));
      final rows = jsonDecode(await File(corpus!).readAsString()) as List;
      final bodies = {
        for (final row in rows) row[0] as String: row[2] as String,
      };
      final directory = await Directory.systemTemp.createTemp('arcadia-qx-');
      addTearDown(() => directory.delete(recursive: true));
      var requests = 0;
      final service = RuleProviderService(
        client: MockClient((request) async {
          requests++;
          return http.Response.bytes(
            utf8.encode(bodies[request.url.toString()]!),
            200,
          );
        }),
        storageRoot: () async => directory,
      );
      addTearDown(service.dispose);
      var total = 0;
      var providers = 0;
      var globs = 0;
      for (final entry in rules) {
        final url = entry.uri.toString();
        final body = bodies[url]!;
        RuleDocument.checkSize(body);
        final result = QxFilter.preview((
          text: body,
          url: url,
          interval: entry.qx!.interval,
          force: 'REJECT',
          fallback: null,
          localOnly: false,
        ));
        final draft = RuleDocument.merge(('', result.document, null));
        final profile = ProfileRuleOverrides.compose((
          'rules: ["MATCH,DIRECT"]',
          draft.text,
        ));
        final report = await service.prepare('qx', profile);
        if (result.providerTarget == null) {
          expect(report.paths, isEmpty);
          expect(jsonDecode(profile)['rules'], hasLength(result.count + 1));
        } else {
          providers++;
          expect(result.document.length, lessThan(1024));
          expect(report.states.single.error, isNull, reason: entry.name);
          expect(report.states.single.entries, result.count);
          final lines = File(report.paths.values.single)
              .openRead()
              .transform(utf8.decoder)
              .transform(const LineSplitter());
          globs += await lines
              .where((line) => line.startsWith('DOMAIN-REGEX,(?:^|[.])'))
              .length;
        }
        final wire = ConfigConverter.convertClashYamlToJson(
          profile,
          ruleProviderPaths: report.paths,
          requireCompleteRules: true,
        );
        expect(
          await core.testConfig(configJson: wire),
          isTrue,
          reason: entry.name,
        );
        total += result.count;
      }
      expect(total, 100052);
      expect(globs, 41);
      expect(providers, 13);
      expect(requests, providers);
    },
    skip: page == null || corpus == null || native.isEmpty,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
