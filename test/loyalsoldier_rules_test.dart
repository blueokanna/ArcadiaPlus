import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/rule_catalog.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;

import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const root = String.fromEnvironment('RULESET_FIXTURE_DIR');
  const meta = String.fromEnvironment('METACUBEX_FIXTURE_DIR');
  const library = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  test(
    'default feeds avoid user names and keep explicit profile policies intact',
    () {
      final profile = {
        'proxies': [
          {'name': 'node', 'type': 'http', 'server': '127.0.0.1', 'port': 8000},
        ],
        'rule-providers': {
          'loyalsoldier-direct': {
            'type': 'inline',
            'behavior': 'domain',
            'payload': ['www.example.org'],
          },
        },
      };
      final expanded = RuleCatalog.expand(profile);
      final builtins = expanded['_defaultRuleSets'] as Map;
      expect(builtins['direct'], '_loyalsoldier-direct');
      for (final entry in builtins.entries) {
        final spec = expanded['rule-providers'][entry.value];
        expect(spec['interval'], 86400);
        expect(spec['url'], endsWith('/${entry.key}.txt'));
      }
      Map config(Map extra) => jsonDecode(
        ConfigConverter.convertClashYamlToJson(
          jsonEncode({...profile, ...extra}),
        ),
      );
      final defaults = config({});
      expect(defaults['dns']['enhanced_mode'], 'fake-ip');
      for (final host in RuleCatalog.proxyHosts) {
        expect(defaults['dns']['nameserver_policy'][host], isNotEmpty);
        expect(defaults['rules'], contains(containsPair('payload', host)));
      }
      expect(
        defaults['dns']['nameserver_policy'].containsKey('+.ksfwni.cn'),
        isFalse,
      );
      final explicit = config({
        'rules': ['DOMAIN,hls.ksfwni.cn,REJECT', 'MATCH,DIRECT'],
        'dns': {
          'nameserver-policy': {'+.ksfwni.cn': '10.0.0.53'},
        },
      });
      expect(explicit['rules'].map((r) => r['outbound']), ['REJECT', 'DIRECT']);
      expect(explicit['dns']['nameserver_policy'], {
        '+.ksfwni.cn': ['10.0.0.53'],
      });
    },
  );

  test('HLS manifests, keys and segments reach the selected HTTP outbound', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(library).absolute.path),
    );
    final outbound = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final portReservation = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final port = portReservation.port;
    await portReservation.close();
    final connections = <String>[];
    const master = 'http://www.51cg1.com/master.m3u8';
    const playlist = 'http://hls.ksfwni.cn/media.m3u8';
    const key = 'http://ts.zhixunkeji.xyz/key';
    const init = 'http://tx-vv.doudou520.online/init.mp4';
    const segment = 'http://mts.hhjd.mobi/segment.ts';
    const resources = {
      'www.51cg1.com': '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n$playlist',
      'hls.ksfwni.cn':
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="$key"\n#EXT-X-MAP:URI="$init"\n#EXTINF:1,\n$segment',
      'ts.zhixunkeji.xyz': '0123456789abcdef',
      'tx-vv.doudou520.online': 'initialization data',
      'mts.hhjd.mobi': 'segment payload',
    };
    outbound.listen((request) async {
      final host = request.headers.host!;
      connections.add(host);
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 Connection established\r\n\r\n');
      await socket.flush();
      final body = resources[host];
      await for (final _ in socket) {
        final status = body == null ? '404 Not Found' : '200 OK';
        socket.write(
          'HTTP/1.1 $status\r\nContent-Length: ${body?.length ?? 0}\r\nConnection: close\r\n\r\n${body ?? ''}',
        );
        await socket.flush();
        await socket.close();
        break;
      }
    });
    final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    Future<String> get(String url) async {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      expect(
        response.statusCode,
        HttpStatus.ok,
        reason: '$url, observed CONNECT hosts: $connections',
      );
      return utf8.decoder.bind(response).join();
    }

    try {
      // The built-in routing table includes GEOIP,CN even when the HLS
      // domains match earlier. Initialize it exactly as the application does.
      await core.setGeoipDatabasePath(
        path: File('assets/Country.mmdb').absolute.path,
      );
      final config = ConfigConverter.convertClashYamlToJson(
        jsonEncode({
          'mixed-port': port,
          'dns': {'enable': false},
          'proxies': [
            {
              'name': 'media-outbound',
              'type': 'http',
              'server': '127.0.0.1',
              'port': outbound.port,
            },
          ],
        }),
        requireCompleteRules: true,
      );
      await core.initializeCorduit(configJson: config);
      await core.startCorduit();
      final masterBody = await get(master);
      expect(
        masterBody,
        resources[Uri.parse(master).host],
        reason: 'observed CONNECT hosts: $connections',
      );
      final variantUrl = masterBody.split('\n').last;
      final media = await get(variantUrl);
      for (final match in RegExp('URI="([^"]+)"').allMatches(media)) {
        final url = match.group(1)!;
        expect(await get(url), resources[Uri.parse(url).host]);
      }
      expect(
        await get(media.split('\n').last),
        resources[Uri.parse(segment).host],
      );
      expect(connections, resources.keys.toList());
    } finally {
      client.close(force: true);
      await core.stopCorduit();
      await outbound.close(force: true);
      RustLib.dispose();
    }
  }, skip: library.isEmpty);
  test('GEOSITE category snapshots retain every domain condition', () async {
    final cache = await Directory.systemTemp.createTemp('geosite-reference-');
    final service = RuleProviderService(
      storageRoot: () async => cache,
      client: MockClient((request) async {
        final file = File('$meta/geosite-${request.url.pathSegments.last}');
        return http.Response.bytes(await file.readAsBytes(), 200);
      }),
    );
    try {
      for (final name in ['cn', 'geolocation-!cn', 'apple@cn']) {
        final report = await service.prepare(
          name,
          'rules: ["GEOSITE,$name,DIRECT"]',
        );
        final source = await File('$meta/geosite-$name.list').readAsLines();
        expect(report.states.single.error, isNull, reason: name);
        expect(report.entryCount, source.length, reason: name);
        final regexes = source.where(
          (line) => line.startsWith('DOMAIN-REGEX,'),
        );
        if (regexes.isEmpty) continue;
        final entries = await File(report.paths[name]!).readAsLines();
        for (final regex in regexes) {
          expect(
            entries.contains('regexp:${regex.substring(13)}'),
            isTrue,
            reason: regex,
          );
        }
      }
    } finally {
      service.dispose();
      await cache.delete(recursive: true);
    }
  }, skip: meta.isEmpty);

  test('native MRS validation publishes intact sets and retains them on invalid refresh', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(library).absolute.path),
    );
    final cache = await Directory.systemTemp.createTemp('mrs-reference-');
    final domain = await File('$meta/geosite-cn.mrs').readAsBytes();
    final cidr = await File('$meta/geoip-cn.mrs').readAsBytes();
    var response = domain;
    var validations = 0;
    final service = RuleProviderService(
      storageRoot: () async => cache,
      client: MockClient((_) async => http.Response.bytes(response, 200)),
      mrsValidator: ({required bytes, required behavior}) {
        validations++;
        return core.validateMrs(bytes: bytes, behavior: behavior);
      },
    );
    try {
      for (final behavior in ['domain', 'ipcidr']) {
        final profile =
            'rule-providers: {cn: {type: http, url: https://example.test/cn.mrs, behavior: $behavior}}';
        response = behavior == 'domain' ? domain : cidr;
        final good = await service.prepare(behavior, profile);
        expect(good.states.single.error, isNull, reason: behavior);
        expect(good.entryCount, greaterThan(1));
        expect(await File(good.paths['cn']!).readAsBytes(), response);
        final previous = validations;
        final same = await service.prepare(behavior, profile, force: true);
        expect(same.states.single.error, isNull);
        expect(same.entryCount, good.entryCount);
        expect(validations, previous);
        for (final bad in [
          response.sublist(0, response.length ~/ 2),
          behavior == 'domain' ? cidr : domain,
        ]) {
          response = bad;
          final retry = await service.prepare(behavior, profile, force: true);
          expect(retry.states.single.error, isNotNull);
          expect(retry.paths, good.paths);
        }
        expect(validations, previous + 2);
      }
    } finally {
      service.dispose();
      await cache.delete(recursive: true);
      RustLib.dispose();
    }
  }, skip: meta.isEmpty || library.isEmpty);
  test(
    'official domain and CIDR snapshots load without dropping entries',
    () async {
      final cache = await Directory.systemTemp.createTemp('rules-reference-');
      final service = RuleProviderService(storageRoot: () async => cache);
      try {
        for (final name in [
          'direct',
          'proxy',
          'reject',
          'private',
          'cncidr',
          'lancidr',
          'gfw',
          'telegramcidr',
        ]) {
          final source = File('$root/$name.txt').absolute.path
              .replaceAll('\\', '/');
          final report = await service.prepare(name, '''
rule-providers:
  reference:
    type: file
    behavior: ${name.endsWith('cidr') ? 'ipcidr' : 'domain'}
    path: '$source'
''', allowLocalFiles: true);
          final state = report.states.single;
          expect(state.ready, true, reason: '$name: ${state.error}');
          expect(state.skipped, 0, reason: name);
          expect(state.entries, greaterThan(0), reason: name);
        }
      } finally {
        service.dispose();
        await cache.delete(recursive: true);
      }
    },
    skip: root.isEmpty
        ? 'Pass RULESET_FIXTURE_DIR with official downloaded snapshots.'
        : false,
  );
}
