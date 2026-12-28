import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/applied_configuration.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const current = 'Corduit v0.4.8';
  test('conversion snapshot preserves wire bytes, credentials and routing metadata', () {
    const yaml = '''
mixed-port: 17890
authentication: ['用户:密碼']
rules: ['AND,((NETWORK,tcp),(GEOIP,CN)),DIRECT', 'MATCH,REJECT']
''';
    final expected = ConfigConverter.convertClashYamlToJson(yaml);
    final original = AppliedConfiguration(expected);
    expect(original.probeListener?.user, '用户');
    for (final rollback in [true, false]) {
      final tree = ConfigConverter.convertClashYaml(yaml);
      final (source, snapshot) = AppliedConfiguration.encode(
        tree,
        keepRollback: rollback,
      );
      tree.clear();
      expect(source, expected);
      expect(snapshot.sameAs(original), isTrue);
      expect(snapshot.sameAs(null), isFalse);
      expect(snapshot.sameAs(AppliedConfiguration('$source ')), isFalse);
      expect(snapshot.probeListener, original.probeListener);
      expect(snapshot.needsGeoIp(current), isTrue);
      expect(snapshot.rollbackSource, rollback ? expected : isNull);
    }
  });

  test('GeoIP checks use the final rule tree and retain legacy discovery', () {
    for (final (yaml, needsDatabase) in [
      ("rules: ['MATCH,DIRECT']", false),
      ("rules: ['GEOIP,LAN,DIRECT', 'GEOIP,private,DIRECT']", false),
      ("rules: ['AND,((NETWORK,tcp),(GEOIP,LAN)),DIRECT']", false),
      ("rules: ['GEOIP,CN,DIRECT,no-resolve']", true),
      (
        "rules: ['SUB-RULE,(NETWORK,tcp),regional', 'MATCH,DIRECT']\n"
            "sub-rules: {regional: ['GEOIP,CN,REJECT']}",
        true,
      ),
      (
        "rules: [{match: 'NOT,((OR,((GEOIP,US),(GEOIP,LAN))))', action: reject}]",
        true,
      ),
      (
        "proxies: [{name: p, type: socks5, server: 192.0.2.1, port: 1080}]",
        true,
      ),
    ]) {
      final source = ConfigConverter.convertClashYamlToJson(yaml);
      final saved = AppliedConfiguration(source, keepRollback: true);
      expect(saved.needsGeoIp(current), needsDatabase, reason: yaml);
      expect(
        AppliedConfiguration.requiresGeoIp(source),
        needsDatabase,
        reason: yaml,
      );
      expect(saved.needsGeoIp('Corduit v0.4.7'), isTrue);
      expect(saved.needsGeoIp(''), isTrue);
      expect(saved.rollbackSource, source);
    }
    for (final source in [
      '{}',
      '{"rules":[]}',
      '{"rules":[{"rule_type":"geosite"}]}',
    ]) {
      expect(AppliedConfiguration(source).needsGeoIp(current), isTrue);
    }
    expect(
      const AppliedConfiguration.fromFingerprint('unknown').needsGeoIp(current),
      isTrue,
    );
  });

  test('DNS country filtering follows effective fallback and defaults', () {
    bool needs(String dns, {DnsSettings? settings}) => AppliedConfiguration(
      ConfigConverter.convertClashYamlToJson(
        "rules: ['MATCH,DIRECT']\ndns: {$dns}",
        dnsSettings: settings,
      ),
    ).needsGeoIp(current);
    const fallback = 'fallback: [https://1.1.1.1/dns-query]';
    expect(needs('fallback-filter: {geoip: true}'), isFalse);
    expect(needs(fallback), isTrue);
    expect(needs('$fallback, fallback-filter: {geoip-code: US}'), isTrue);
    expect(needs('$fallback, fallback-filter: {geoip: false}'), isFalse);
    expect(needs(fallback, settings: DnsSettings(overrideDns: true)), isFalse);
    expect(
      needs(
        '',
        settings: DnsSettings(
          overrideDns: true,
          fallback: ['https://1.1.1.1/dns-query'],
        ),
      ),
      isTrue,
    );
  });

  test(
    'large configurations retain identity without retaining their source',
    () {
      final source =
          '{"rules":[${List.filled(10000, '"域名.example"').join(',')}]}';
      final applied = AppliedConfiguration(source);
      final rollback = AppliedConfiguration(source, keepRollback: true);
      final digest = sha256.convert(utf8.encode(source)).toString();
      expect(rollback.matchesFingerprint(digest), isTrue);
      expect(rollback.rollbackSource, source);
      expect(applied.rollbackSource, isNull);
      expect(applied.matches(source), isTrue);
      expect(applied.matches(source.replaceFirst('域名', '域明')), isFalse);
      expect(applied.matches('$source '), isFalse);
    },
  );

  test('extension staging restores UTF-8 and preserves the previous file on failure', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-stage-');
    addTearDown(() => dir.delete(recursive: true));
    final target = File('${dir.path}${Platform.pathSeparator}config.json');
    await target.writeAsString('{"profile":"旧文档"}');
    const source = '{"profile":"备份"}\n';
    await AppliedConfiguration(
      source,
      keepRollback: true,
    ).writeRollback(target);
    await expectLater(
      AppliedConfiguration('{}').writeRollback(target),
      throwsStateError,
    );
    expect(await target.readAsString(), source);
    expect(await dir.list().length, 1);
  });

  test(
    'extension rollback keeps the exact previous document when requested',
    () {
      const previous = '{"profile":"旧配置"}';
      final saved = AppliedConfiguration(previous, keepRollback: true);
      final replacement = AppliedConfiguration(
        '{"profile":"新配置"}',
        keepRollback: true,
      );
      expect(saved.rollbackSource, previous);
      expect(saved.matches(previous), isTrue);
      expect(replacement.matches(previous), isFalse);
    },
  );
}
