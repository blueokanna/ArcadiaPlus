import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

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

/// Corduit validates and executes locally selected WebAssembly modules.
abstract final class ProfilePolicy {
  static ({String text, bool inherit, bool isolated, Object? dns}) _request(
    (String, String) args,
  ) {
    final (source, overrides) = args;
    final profile = ProfileRuleOverrides.document(source, overrides);
    // This flag belongs to the app. Corduit rejects private top-level keys.
    final inherit =
        profile.remove(RuleCatalog.inheritDefaultRoutingKey) == true;
    final isolated = profile.remove(ModuleResolvers.isolated) == true;
    return (
      text: jsonEncode(profile),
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
    required Uint8List policy,
    ProfileWorker? reviewedWorker,
  }) async {
    if (_busy) throw StateError('A transform is already running');
    if (policy.length < 8 ||
        policy.length > (reviewedWorker == null ? 4 : 16) << 20 ||
        ByteData.sublistView(policy).getUint64(0) != 0x0061736d01000000) {
      throw const FormatException('Invalid WASM module');
    }
    _busy = true;
    try {
      final request = await compute(_request, (source, overrides));
      final output = reviewedWorker != null
          ? await reviewedWorker.run(policy, request.text)
          : await native.transformProfile(module: policy, source: request.text);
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
          ? '模块执行失败或超出预算，请检查 transform 导出和返回的配置。'
          : 'WASM execution failed or exceeded its budget. Check the transform export and returned profile.';
    }
    return zh
        ? '请检查脚本编码、WASM 接口和配置格式。'
        : 'Check script encoding, WASM exports and profile format.';
  }
}
