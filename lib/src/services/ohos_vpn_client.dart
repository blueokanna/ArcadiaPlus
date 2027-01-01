import 'dart:convert';

import 'package:flutter/services.dart';

import '../rust/types.dart'
    show
        ActiveConnection,
        ConnectionWindowDto,
        RuleDto,
        RuleSearchResultDto,
        RuleWindowDto,
        SpeedMeasurement,
        TrafficStats;

BigInt _counter(Map data, String key) {
  final value = BigInt.parse(data[key] as String, radix: 10);
  if (value.isNegative || value.bitLength > 64) {
    throw FormatException('Invalid VPN counter $key');
  }
  return value;
}

/// One observation from the process that owns the TUN. Counters travel as
/// decimal strings to preserve all 64 bits across the ArkTS number boundary.
final class OhosVpnSnapshot {
  OhosVpnSnapshot._(
    this.session,
    this.profileId,
    this.fingerprint,
    this.mode,
    this.traffic,
    this.totalConnections,
    this.activeConnections,
  );

  final String session;
  final String? profileId;
  final String fingerprint;
  final String mode;
  final TrafficStats traffic;
  final BigInt totalConnections;
  final BigInt activeConnections;

  factory OhosVpnSnapshot.decode(Map<Object?, Object?> envelope) {
    final session = envelope['session'] as String;
    final profile = envelope['profileId'] as String;
    final data = jsonDecode(envelope['data'] as String) as Map;
    final fingerprint = data['fingerprint'] as String;
    if (session.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const FormatException('Invalid VPN configuration identity');
    }
    final mode = switch (data['mode']) {
      1 => 'global',
      2 => 'direct',
      3 => 'rule',
      _ => throw const FormatException('Invalid VPN routing mode'),
    };
    BigInt counter(String key) => _counter(data, key);
    BigInt total(BigInt direct, BigInt proxy) {
      final sum = direct + proxy;
      return sum.bitLength > 64 ? (BigInt.one << 64) - BigInt.one : sum;
    }

    final directUp = counter('direct_upload');
    final directDown = counter('direct_download');
    final proxyUp = counter('proxy_upload');
    final proxyDown = counter('proxy_download');
    return OhosVpnSnapshot._(
      session,
      profile.isEmpty ? null : profile,
      fingerprint,
      mode,
      TrafficStats(
        upload: total(directUp, proxyUp),
        download: total(directDown, proxyDown),
        uploadSpeed: counter('upload_speed'),
        downloadSpeed: counter('download_speed'),
        directUpload: directUp,
        directDownload: directDown,
        proxyUpload: proxyUp,
        proxyDownload: proxyDown,
      ),
      counter('total_connections'),
      counter('active_connections'),
    );
  }
}

/// Bind every operation, including continuation pages, to the observed session.
final class OhosVpnClient {
  const OhosVpnClient(this.channel, this.session);
  final MethodChannel channel;
  final String session;

  Future<String> _request(
    String method, [
    Map<String, String> arguments = const {},
  ]) async {
    final reply = await channel.invokeMethod<String>(method, {
      ...arguments,
      'session': session,
    });
    if (reply == null || reply.isEmpty) {
      throw StateError('Missing VPN response');
    }
    return reply;
  }

  Future<String> selector(String group, [String? member]) =>
      _request('selector', {'group': group, 'member': ?member});

  Future<bool> setMode(String mode) async =>
      await _request('set-mode', {'mode': mode}) == mode;

  Future<int> measureLatency(String tag, String url, int timeoutMs) async {
    final result = jsonDecode(
      await _request('latency', {
        'argument': jsonEncode({
          'tag': tag,
          'url': url,
          'timeout_ms': timeoutMs,
        }),
      }),
    ) as Map;
    if (result['ms'] case final int ms when ms >= 0 && ms <= timeoutMs) {
      return ms;
    }
    // Native returns a fixed diagnostic code or an HTTP status number.
    throw StateError(result['error'] as String? ?? 'unavailable');
  }

  Future<List<String>> speedProxyTags() async {
    final tags = <String>[];
    String? cursor;
    do {
      final reply = await _request('speed-tags', {'argument': ?cursor});
      final page = jsonDecode(reply) as Map;
      final rows = (page['tags'] as List).cast<String>();
      final next = page['next'] as String?;
      if (rows.any((tag) => tag.trim().isEmpty) ||
          (next != null &&
              (rows.isEmpty ||
                  !_validTicket(next) ||
                  (cursor != null &&
                      BigInt.parse(next) <= BigInt.parse(cursor))))) {
        throw const FormatException('Invalid VPN speed test page');
      }
      tags.addAll(rows);
      cursor = next;
    } while (cursor != null);
    return tags;
  }

  static bool _validTicket(String value) =>
      RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(value) &&
      BigInt.parse(value).bitLength <= 64;

  Future<String> prepareSpeed(String? tag) async {
    final ticket = await _request('speed-prepare', {
      'argument': jsonEncode(tag),
    });
    if (!_validTicket(ticket)) {
      throw const FormatException('Invalid VPN speed test ticket');
    }
    return ticket;
  }

  Future<void> cancelSpeed(String ticket) async {
    await _request('speed-cancel', {'argument': ticket});
  }

  Future<SpeedMeasurement> measureSpeed(String ticket, String? tag) async {
    final reply = await _request('speed-run', {'argument': ticket});
    final data = jsonDecode(reply) as Map;
    if (data['path'] != (tag == null ? 'direct' : 'proxy') ||
        data['tag'] != tag) {
      throw const FormatException('VPN speed test used a different path');
    }
    return SpeedMeasurement(
      tag: tag,
      ip: data['ip'] as String,
      isp: data['isp'] as String?,
      city: data['city'] as String?,
      serverOperator: data['server_operator'] as String,
      serverCity: data['server_city'] as String?,
      colo: data['colo'] as String?,
      latencyMs: (data['latency_ms'] as num).toDouble(),
      downloadMbps: (data['download_mbps'] as num).toDouble(),
      uploadMbps: (data['upload_mbps'] as num).toDouble(),
      downloadBytes: BigInt.from(data['download_bytes'] as int),
      uploadBytes: BigInt.from(data['upload_bytes'] as int),
    );
  }

  Future<RuleWindowDto> ruleWindow({
    required int offset,
    required int limit,
    required bool refresh,
  }) => _readRules(offset: offset, limit: limit, refresh: refresh);

  Future<RuleWindowDto> ruleMatches({
    required String needle,
    required int offset,
    required int limit,
    required bool refresh,
  }) => _readRules(
    offset: offset,
    limit: limit,
    refresh: refresh,
    needle: needle,
  );

  Future<RuleSearchResultDto> searchRules({
    required String needle,
    required int limit,
  }) async {
    final result = await _readRules(
      offset: 0,
      limit: limit,
      refresh: false,
      needle: needle,
    );
    return RuleSearchResultDto(
      matched: result.total,
      truncated: result.total > result.rules.length,
      rules: result.rules,
    );
  }

  // One UI window may span multiple byte-limited CommonEvent replies.
  Future<RuleWindowDto> _readRules({
    required int offset,
    required int limit,
    required bool refresh,
    String? needle,
  }) async {
    RangeError.checkValueInInterval(limit, 1, 500, 'limit');
    RangeError.checkNotNegative(offset, 'offset');
    final rows = <RuleDto>[];
    int? total;
    BigInt? hits;
    do {
      final start = offset + rows.length;
      final argument = jsonEncode({
        'offset': start,
        'limit': limit - rows.length,
        'refresh': refresh && rows.isEmpty,
        'needle': needle,
      });
      final data =
          jsonDecode(await _request('rules', {'argument': argument})) as Map;
      final count = data['total'] as int;
      final page = data['rows'] as List;
      if (count < 0 ||
          (total != null && count != total) ||
          data['offset'] != start.clamp(0, count) ||
          page.length > limit - rows.length ||
          (page.isEmpty ? start < count : start + page.length > count)) {
        throw const FormatException('Inconsistent VPN rule window');
      }
      total = count;
      hits ??= _counter(data, 'total_matches');
      for (final row in page.cast<Map>()) {
        rows.add(
          RuleDto(
            ruleType: row['rule_type'] as String,
            payload: row['payload'] as String,
            outbound: row['outbound'] as String,
            matchedCount: _counter(row, 'matched_count'),
          ),
        );
      }
    } while (rows.length < limit && offset + rows.length < total);
    return RuleWindowDto(
      total: total,
      offset: offset.clamp(0, total),
      totalMatches: hits,
      rules: rows,
    );
  }

  Future<bool> close(String id) async {
    // A restarted tracker can reuse a native ID while its old detail sheet is open.
    final prefix = '$session/';
    if (!id.startsWith(prefix) || id.length == prefix.length) return false;
    return await _request('close', {'argument': id.substring(prefix.length)}) ==
        'true';
  }

  Future<void> closeAll() async {
    if (await _request('close-all') != 'true') {
      throw StateError('Could not close VPN connections');
    }
  }

  Future<List<ActiveConnection>> connections({
    required bool Function() isCurrent,
  }) async => (await _readConnections(isCurrent)).rows;

  Future<ConnectionWindowDto> connectionWindow({
    required int offset,
    required bool Function() isCurrent,
  }) => _readConnections(isCurrent, offset: offset);

  Future<ConnectionWindowDto> _readConnections(
    bool Function() isCurrent, {
    int? offset,
  }) async {
    final rows = <ActiveConnection>[];
    int? total, first;
    String? cursor = offset == null ? null : 'window:$offset';
    do {
      final reply = await _request('connections', {'argument': ?cursor});
      if (!isCurrent()) {
        return const ConnectionWindowDto(total: 0, offset: 0, rows: []);
      }
      final page = jsonDecode(reply) as Map;
      final next = page['next'] as String?;
      final entries = page['rows'] as List;
      if (offset != null) {
        total ??= page['total'] as int;
        first ??= page['offset'] as int;
        if (first < 0 ||
            first > total ||
            first > offset ||
            first % 20 != 0 ||
            rows.length + entries.length > 20 ||
            first + rows.length + entries.length > total) {
          throw const FormatException('Invalid VPN connection window');
        }
      }
      if (next != null && (entries.isEmpty || next == cursor || next.isEmpty)) {
        throw const FormatException('Invalid VPN connection cursor');
      }
      for (final row in entries.cast<Map>()) {
        rows.add(
          ActiveConnection(
            id: '$session/${row['id'] as String}',
            inboundTag: row['inbound_tag'] as String,
            outboundTag: row['outbound_tag'] as String,
            host: row['host'] as String,
            destinationIp: row['destination_ip'] as String?,
            destinationPort: row['destination_port'] as int,
            protocol: row['protocol'] as String,
            network: row['network'] as String,
            uploadBytes: _counter(row, 'upload_bytes'),
            downloadBytes: _counter(row, 'download_bytes'),
            startTime: _counter(row, 'start_time'),
            rule: row['rule'] as String,
            rulePayload: row['rule_payload'] as String,
            processName: row['process_name'] as String?,
          ),
        );
      }
      cursor = next;
    } while (cursor != null);
    if (total != null && rows.length != (total - first!).clamp(0, 20)) {
      throw const FormatException('Incomplete VPN connection window');
    }
    return ConnectionWindowDto(
      total: total ?? rows.length,
      offset: first ?? 0,
      rows: rows,
    );
  }
}
