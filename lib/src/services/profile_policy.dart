import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../rust/api.dart' as native;
import 'config_converter.dart';
import 'profile_rule_overrides.dart';
import 'module_resolvers.dart';
import 'profile_worker.dart';
import 'rule_catalog.dart';

typedef ProfilePreview = ({
  String text,
  ({int nodes, int groups, int rules, int remote, bool dnsChanged}) summary,
});

/// Local, explicit transforms only. The app never evaluates JS on its own VM.
abstract final class ProfilePolicy {
  static String _jsRequest(Uint8List script, Map<String, dynamic> profile) {
    if (script.isEmpty || script.length > 1 << 20) {
      throw const FormatException('Expected a script of at most 1 MiB');
    }
    final random = Random.secure();
    final epoch = DateTime.now().microsecondsSinceEpoch * 1000;
    final snapshot = StringBuffer(epoch.toRadixString(16).padLeft(16, '0'));
    for (var i = 0; i < 96; i++) {
      snapshot.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return jsonEncode({
      'args': [snapshot.toString(), utf8.decode(script), profile],
    });
  }

  static ({String text, bool inherit, bool isolated, Object? dns}) _request(
    (String, String, Uint8List?) args,
  ) {
    final (source, overrides, script) = args;
    final profile = ProfileRuleOverrides.document(source, overrides);
    // This flag belongs to the app. Corduit rejects private top-level keys.
    final inherit =
        profile.remove(RuleCatalog.inheritDefaultRoutingKey) == true;
    final isolated = profile.remove(ModuleResolvers.isolated) == true;
    return (
      text: script == null ? jsonEncode(profile) : _jsRequest(script, profile),
      inherit: inherit,
      isolated: isolated,
      dns: profile['dns'],
    );
  }

  static ProfilePreview _inspect((String, bool, bool, Object?) args) {
    final (output, inherit, isolated, dns) = args;
    final profile = jsonDecode(output) as Map<String, dynamic>;
    final rules = profile['rules'];
    final terminal = RegExp(r'^(?:MATCH|FINAL)\s*,', caseSensitive: false);
    var text = output;
    if (isolated) {
      profile[ModuleResolvers.isolated] = true;
      text = jsonEncode(profile);
    }
    if (inherit &&
        rules is List &&
        !rules.any(
          (r) => terminal.hasMatch(RuleCatalog.routingLine(r).trimLeft()),
        )) {
      profile[RuleCatalog.inheritDefaultRoutingKey] = true;
      text = jsonEncode(profile);
    }
    try {
      if (!const ['proxies', 'proxy-groups', 'rules'].any(
        (key) => profile[key] is List && (profile[key] as List).isNotEmpty,
      )) {
        throw const FormatException('Expected Clash output');
      }
      ConfigConverter.validateSubscriptionDocument(
        profile,
        requireEveryNode: true,
      );
    } catch (_) {
      throw const FormatException('Output failed profile validation');
    }
    final providers = profile['rule-providers'] ?? profile['rule_providers'];
    return (
      text: text,
      summary: (
        nodes: (profile['proxies'] as List?)?.length ?? 0,
        groups: (profile['proxy-groups'] as List?)?.length ?? 0,
        rules: (rules as List?)?.length ?? 0,
        remote: providers is Map
            ? providers.values
                  .where((v) => v is Map && v['type'] == 'http')
                  .length
            : 0,
        dnsChanged: !const DeepCollectionEquality().equals(dns, profile['dns']),
      ),
    );
  }

  static bool _busy = false;
  static Future<ProfilePreview> preview({
    required String source,
    required String overrides,
    required ({Uint8List bytes, bool javascript}) policy,
    ProfileWorker? reviewedWorker,
  }) async {
    if (_busy) throw StateError('A transform is already running');
    _busy = true;
    try {
      final request = await compute(_request, (
        source,
        overrides,
        policy.javascript ? policy.bytes : null,
      ));
      var module = policy.bytes;
      if (policy.javascript) {
        final asset = await rootBundle.load('assets/profile-js.wasm');
        module = Uint8List.sublistView(asset);
      }
      final output = reviewedWorker != null
          ? await reviewedWorker.run(module, request.text)
          : await native.transformProfile(module: module, source: request.text);
      return await compute(_inspect, (
        output,
        request.inherit,
        request.isolated,
        request.dns,
      ));
    } finally {
      _busy = false;
    }
  }

  static String failure(Object error, bool zh) {
    final message = error.toString();
    if (message.contains('already running')) {
      return zh
          ? '已有转换正在运行，请稍后重试。'
          : 'Another transform is running. Try again after it finishes.';
    }
    if (message.contains('failed profile validation')) {
      return zh
          ? '脚本输出未通过配置校验。请检查节点、策略组和规则引用。'
          : 'The output failed validation. Check proxies, groups and rule targets.';
    }
    if (message.contains('execution failed')) {
      return zh
          ? '脚本异常或执行超限。请检查 main(config) 和返回值。'
          : 'Script execution failed or exceeded its budget. Check main(config) and the returned profile.';
    }
    return zh
        ? '请检查脚本编码、WASM 接口和配置格式。'
        : 'Check script encoding, WASM exports and profile format.';
  }
}
