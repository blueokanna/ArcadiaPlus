import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Only scalar fields from the public IP page are consumed. The site can
/// publish a single-source assessment before it has a multi-source snapshot.
final class CheckIpAssessment {
  const CheckIpAssessment._({
    required this.asn,
    required this.owner,
    required this.company,
    required this.ipType,
    required this.native,
    required this.longitude,
    required this.latitude,
    required this.location,
    required this.score,
    required this.overall,
    required this.level,
    required this.confidence,
    required this.consensus,
    required this.agreement,
    required this.sources,
    required this.updatedAt,
    required this.partial,
  });

  final String? asn,
      owner,
      company,
      ipType,
      location,
      level,
      consensus,
      sources;
  final bool? native;
  final bool partial;
  final double? longitude, latitude;
  final int? score, overall, confidence, agreement;
  final DateTime? updatedAt;

  String? get networkLabel => switch ((consensus ?? ipType)?.toLowerCase()) {
    'datacenter' || 'data_center' || 'hosting' => 'DataCenter',
    'residential' => 'Residential',
    'mobile' => 'Mobile',
    'business' => 'Business',
    'isp' => 'ISP',
    _ => consensus ?? ipType,
  };

  static Future<CheckIpAssessment?> read(
    Dio client,
    InternetAddress address,
  ) async {
    final body = await _probeBody(
      client,
      Uri.https('checkip.com', '/ip/${address.address}/'),
    );
    return parse(body, address);
  }

  static Future<CheckIpAssessment?> parse(
    Stream<Uint8List> body,
    InternetAddress address,
  ) async {
    final script = await _readSnapshot(body);
    if (script == null) return null;
    return fromSnapshot(
      utf8.decoder.fuse(json.decoder).convert(script),
      address,
    );
  }

  /// Read the fields for [address] from a decoded Nuxt reference table.
  static CheckIpAssessment? fromSnapshot(
    Object? values,
    InternetAddress address,
  ) {
    if (values is! List) return null;
    // Nuxt serializes references as array indices. Follow only the known
    // fixed-depth references, never recursively expand an untrusted graph.
    Object? deref(Object? index) =>
        index is int && index >= 0 && index < values.length
        ? values[index]
        : null;
    Map object(Object? index) => switch (deref(index)) {
      final Map map => map,
      _ => const {},
    };
    bool sameIp(Map value) {
      final raw = deref(value['ip']);
      return raw is String && InternetAddress.tryParse(raw) == address;
    }

    final lookup = values
        .whereType<Map>()
        .where((e) => e.containsKey('ipData') && sameIp(e))
        .firstOrNull;
    if (lookup == null) return null;
    final info = object(lookup['ipData']);
    if (!sameIp(info)) return null;
    final snapshot = object(lookup['riskSnapshot']);
    final asn = _text(deref(info['asn']))?.toUpperCase();
    final identity = object(snapshot['network_identity']);
    final consensusAsn = _text(deref(object(identity['asn'])['value']))
        ?.toUpperCase();
    final risk =
        sameIp(snapshot) &&
            (asn == null || consensusAsn == null || consensusAsn == asn)
        ? snapshot
        : const {};
    final counts = object(risk['coefficients']);
    final usage = object(risk['network_usage']);
    String? text(Object? ref) => _text(deref(ref));
    int? score(Object? ref) => _range(deref(ref), 0, 100)?.round();
    final available = deref(counts['available_source_count']);
    final total = deref(counts['total_source_count']);
    final native = deref(info['is_native']);
    final ratio = _range(deref(usage['consensus_ratio']), 0, 1);
    final overall = score(risk['risk_score']);
    return CheckIpAssessment._(
      asn:
          asn != null &&
              RegExp(r'^AS[1-9]\d{0,9}$').hasMatch(asn) &&
              int.parse(asn.substring(2)) <= 0xffffffff
          ? asn
          : null,
      owner: text(info['asn_organization']),
      company: text(info['organization']),
      ipType: text(info['ip_type']),
      native: native is bool ? native : null,
      location: text(info['ip_location']),
      longitude: _range(deref(info['longitude']), -180, 180),
      latitude: _range(deref(info['latitude']), -90, 90),
      score: score(info['risk_score']),
      overall: overall,
      level: overall == null ? null : text(risk['risk_level']),
      confidence: score(risk['confidence']),
      consensus: text(usage['consensus']),
      agreement: ratio == null ? null : (ratio * 100).round(),
      sources:
          available is int &&
              total is int &&
              total > 0 &&
              available >= 0 &&
              available <= total
          ? '$available/$total'
          : null,
      updatedAt: DateTime.tryParse(text(risk['updated_at']) ?? '')?.toLocal(),
      partial:
          deref(risk['data_status']) == 'partial' ||
          deref(risk['refreshing']) == true,
    );
  }
}

String? _text(Object? raw) {
  if (raw is! String ||
      raw.length > 200 ||
      RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(raw)) {
    return null;
  }
  final value = raw.trim();
  return const {'', 'unknown', '--'}.contains(value.toLowerCase())
      ? null
      : value;
}

double? _range(Object? raw, int min, int max) =>
    raw is num && raw.isFinite && raw >= min && raw <= max
    ? raw.toDouble()
    : null;

typedef AsnTraffic = ({double human, double bot, String window});

AsnTraffic? parseAsnTraffic(Object? data, String asn) {
  if (data is! Map ||
      data['status'] != 'ok' ||
      data['asn'] != asn ||
      data['stale'] == true ||
      data['scope'] != 'http_requests_observed_by_cloudflare') {
    return null;
  }
  final human = _range(data['human'], 0, 100);
  final bot = _range(data['bot'], 0, 100);
  if (human == null || bot == null || (human + bot - 100).abs() > .1) {
    return null;
  }
  return (human: human, bot: bot, window: _text(data['window']) ?? '');
}

// Each delimiter's initial byte occurs only once in that delimiter. A match
// that straddles chunks needs just a prefix length, even for one-byte chunks.
Future<Uint8List?> _readSnapshot(Stream<Uint8List> body) async {
  const markers = ['id="__NUXT_DATA__"', '>', '</script>'];
  final data = BytesBuilder();
  var phase = 0, matched = 0, size = 0;
  await for (final chunk in body) {
    // Keep the limit on the entire decompressed response, including the tail.
    size += chunk.length;
    if (size > 1536 * 1024) {
      throw const FormatException('IP response too large');
    }
    var offset = 0;
    while (phase < markers.length && offset < chunk.length) {
      final marker = markers[phase];
      final start = offset;
      while (offset < chunk.length && matched < marker.length) {
        final byte = chunk[offset++];
        if (byte == marker.codeUnitAt(matched)) {
          matched++;
        } else {
          matched = byte == marker.codeUnitAt(0) ? 1 : 0;
        }
      }
      if (phase == markers.length - 1) {
        data.add(Uint8List.sublistView(chunk, start, offset));
      }
      if (matched == marker.length) {
        phase++;
        matched = 0;
      }
    }
  }
  if (phase < markers.length) return null;
  final bytes = data.takeBytes();
  return Uint8List.sublistView(bytes, 0, bytes.length - markers.last.length);
}

Future<Stream<Uint8List>> _probeBody(Dio client, Uri uri) async {
  final response = await client.getUri<ResponseBody>(
    uri,
    options: Options(
      followRedirects: false,
      receiveDataWhenStatusError: false,
      responseType: ResponseType.stream,
      validateStatus: (code) => code == 200,
    ),
  );
  return response.data!.stream;
}

Future<String> readProbe(Dio client, Uri uri, {int limit = 65536}) async {
  final body = await _probeBody(client, uri);
  final data = BytesBuilder(copy: false);
  await for (final chunk in body) {
    if (data.length + chunk.length > limit) {
      throw const FormatException('IP response too large');
    }
    data.add(chunk);
  }
  return utf8.decode(data.takeBytes());
}
