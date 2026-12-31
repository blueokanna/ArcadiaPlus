import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'checkip.dart';
import 'ip_probe_client.dart';
import 'proxy_selection_events.dart';
import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';

enum IpNetworkKind { residentialCandidate, mobile, hosting, proxy, unknown }

typedef ExitCoordinates = ({double latitude, double longitude});

/// A provider assessment, not a claim about the owner of an IP address.
class ExitIpReport {
  const ExitIpReport({
    required this.ip,
    required this.source,
    required this.checkedAt,
    this.organization,
    this.countryCode,
    this.location,
    this.coordinates,
    this.network = IpNetworkKind.unknown,
    this.riskScore,
    this.assessment,
    this.traffic,
  });
  final String ip;
  final String source;
  final DateTime checkedAt;
  final String? organization;
  final String? countryCode;
  final String? location;
  final ExitCoordinates? coordinates;
  final IpNetworkKind network;
  final int? riskScore;
  final CheckIpAssessment? assessment;
  final AsnTraffic? traffic;

  ExitIpReport assessed(CheckIpAssessment details, [AsnTraffic? traffic]) =>
      ExitIpReport(
        ip: ip,
        source: 'CheckIP',
        checkedAt: checkedAt,
        organization: details.company ?? details.owner ?? organization,
        countryCode: countryCode,
        location: details.location ?? location,
        coordinates:
            _coordinates(details.latitude, details.longitude) ?? coordinates,
        network: switch (details.networkLabel) {
          'DataCenter' => IpNetworkKind.hosting,
          'Mobile' => IpNetworkKind.mobile,
          'Residential' => IpNetworkKind.residentialCandidate,
          _ => IpNetworkKind.unknown,
        },
        riskScore: details.overall ?? details.score,
        assessment: details,
        traffic: traffic,
      );

  factory ExitIpReport.parse(
    Map<String, dynamic> data, {
    required String source,
  }) {
    final ip = data['ip'];
    final address = ip is String && !ip.contains('%')
        ? InternetAddress.tryParse(ip)
        : null;
    if (address == null ||
        address.isLoopback ||
        address.isLinkLocal ||
        address.isMulticast ||
        address == InternetAddress.anyIPv4 ||
        address == InternetAddress.anyIPv6) {
      throw const FormatException('Invalid exit IP response');
    }
    final risk = data['risk'] is Map ? data['risk'] as Map : const {};
    final isp = data['isp'] is Map ? data['isp'] as Map : const {};
    final location = data['location'] is Map ? data['location'] as Map : data;
    final complete = [
      'is_mobile',
      'is_vpn',
      'is_proxy',
      'is_tor',
      'is_datacenter',
    ].every((key) => risk[key] is bool);
    final kind = risk['is_datacenter'] == true
        ? IpNetworkKind.hosting
        : risk['is_vpn'] == true ||
              risk['is_proxy'] == true ||
              risk['is_tor'] == true
        ? IpNetworkKind.proxy
        : risk['is_mobile'] == true
        ? IpNetworkKind.mobile
        : complete
        ? IpNetworkKind.residentialCandidate
        : IpNetworkKind.unknown;
    final score = risk['risk_score'];
    final country = _reportText(
      location['country_code'] ?? location['countryCode'],
    );
    final city = _reportText(location['city']);
    final region = _reportText(location['country']);
    final label = {?city, ?region}.join(', ');
    return ExitIpReport(
      ip: address.address,
      source: source,
      checkedAt: DateTime.now(),
      organization:
          _reportText(isp['org']) ??
          _reportText(isp['isp']) ??
          _reportText(data['organization']) ??
          _reportText(data['isp']),
      countryCode: country != null && _countryCode.hasMatch(country)
          ? country.toUpperCase()
          : null,
      location: label.isEmpty ? null : label,
      coordinates: _coordinates(location['latitude'], location['longitude']),
      network: kind,
      riskScore: score is num && score.isFinite && score >= 0 && score <= 100
          ? score.toInt()
          : null,
    );
  }
}

final _countryCode = RegExp(r'^[a-zA-Z]{2}$');
final _unsafeReportText = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

String? _reportText(Object? value) {
  if (value is! String ||
      value.length > 200 ||
      _unsafeReportText.hasMatch(value)) {
    return null;
  }
  final text = value.trim();
  return text.isEmpty ? null : text;
}

ExitCoordinates? _coordinates(Object? lat, Object? lon) {
  if (lat is! num ||
      lon is! num ||
      !lat.isFinite ||
      !lon.isFinite ||
      lat.abs() > 90 ||
      lon.abs() > 180 ||
      (lat == 0 && lon == 0)) {
    return null;
  }
  return (latitude: lat.toDouble(), longitude: lon.toDouble());
}

/// Owns one lookup. Route changes cancel sockets and invalidate late replies.
/// No API secrets, disk history or direct fallback while the proxy is selected.
class ExitIpController extends ChangeNotifier {
  ExitIpController({this.clientFactory, DateTime Function()? now})
    : _now = now ?? DateTime.now {
    AppLifecycle.instance.active.addListener(_lifecycle);
    _subscription = ProxySelectionEvents.changes.listen(
      (_) => configure(
        useProxy: _proxy,
        port: _port,
        listener: _listener,
        active: _visible,
        invalidate: true,
      ),
    );
  }
  final IpProbeClientFactory? clientFactory;
  final DateTime Function() _now;
  static const cacheLifetime = Duration(hours: 1);
  DateTime? _lastAttempt;
  ProbeListener? _listener;
  StreamSubscription<String>? _subscription;
  Dio? _client;
  Timer? _debounce;
  Timer? _retry;
  Completer<void>? _cancel;
  bool _disposed = false;
  bool _proxy = false;
  bool _active = false;
  bool _visible = false;
  int _port = 7890;
  int _generation = 0;
  ExitIpReport? ipv4;
  ExitIpReport? ipv6;
  ExitIpReport? get report => ipv6?.source == 'CheckIP' ? ipv6 : ipv4 ?? ipv6;
  bool loading = false;
  bool failed = false;
  bool get canRefresh => _active && !loading;

  void _lifecycle() => configure(
    useProxy: _proxy,
    port: _port,
    listener: _listener,
    active: _visible,
  );

  void hide() => configure(
    useProxy: _proxy,
    port: _port,
    listener: _listener,
    active: false,
  );

  void configure({
    required bool useProxy,
    required int port,
    ProbeListener? listener,
    required bool active,
    bool invalidate = false,
  }) {
    if (_disposed) return;
    _visible = active;
    active =
        active &&
        AppLifecycle.instance.isActive &&
        (!useProxy ||
            (listener?.port ?? port) > 0 && (listener?.port ?? port) <= 65535);
    final changed =
        _proxy != useProxy ||
        _port != port ||
        _listener != listener ||
        invalidate;
    final resumed = !_active && active;
    final suspended = _active && !active;
    _proxy = useProxy;
    _port = port;
    _listener = listener;
    _active = active;
    if (changed || suspended) {
      _generation++;
      _cancelLookup();
      _client?.close(force: true);
      _client = null;
      _debounce?.cancel();
      _retry?.cancel();
      loading = false;
      if (changed) {
        ipv4 = null;
        ipv6 = null;
        failed = false;
        _lastAttempt = null;
      }
    }
    if (changed || resumed || suspended) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    if (active &&
        !loading &&
        !(_debounce?.isActive ?? false) &&
        (_lastAttempt == null ||
            _now().isBefore(_lastAttempt!) ||
            _now().difference(_lastAttempt!) >=
                (failed ? const Duration(seconds: 30) : cacheLifetime))) {
      _debounce?.cancel();
      _debounce = Timer(
        resumed ? Duration.zero : const Duration(milliseconds: 350),
        refresh,
      );
    }
    if (resumed && failed && !(_debounce?.isActive ?? false)) {
      _retry = Timer(const Duration(seconds: 30), refresh);
    }
  }

  void _cancelLookup() {
    final pending = _cancel;
    _cancel = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> refresh() async {
    if (_disposed || !_active || loading) return;
    _retry?.cancel();
    final generation = ++_generation;
    var finished = false;
    bool current() =>
        !finished && !_disposed && _active && generation == _generation;
    loading = true;
    failed = false;
    ipv4 = null;
    ipv6 = null;
    notifyListeners();
    if (!current()) return;
    final client =
        clientFactory?.call(_proxy, _port) ??
        createIpProbeClient(_proxy, _port, listener: _listener);
    _client = client;
    final cancelled = _cancel = Completer<void>();
    final deadline = Timer(const Duration(seconds: 24), _cancelLookup);
    Future<void> enrich(ExitIpReport base) async {
      if (AppMemoryPolicy.underPressure.value) return;
      final address = InternetAddress(base.ip);
      void publish(ExitIpReport updated) {
        if (!current()) return;
        if (address.type == InternetAddressType.IPv4) {
          ipv4 = updated;
        } else {
          ipv6 = updated;
        }
        notifyListeners();
      }

      try {
        final details = await CheckIpAssessment.read(client, address);
        if (!current() || details == null) return;
        publish(base.assessed(details));
        final asn = details.asn;
        if (asn == null || !current() || AppMemoryPolicy.underPressure.value) {
          return;
        }
        final traffic = parseAsnTraffic(
          jsonDecode(
            await readProbe(
              client,
              Uri.https('checkip.com', '/api/asn/traffic', {
                'asn': asn.substring(2),
              }),
            ),
          ),
          asn,
        );
        if (traffic != null) publish(base.assessed(details, traffic));
      } on Exception {
        // A page layout change or unavailable Radar data must not erase an IP.
      }
    }

    Future<void> probe(
      InternetAddressType family,
      List<(String, String)> sources,
    ) async {
      for (final (url, source) in sources) {
        if (!current()) return;
        try {
          final data = jsonDecode(await readProbe(client, Uri.parse(url)));
          if (data is! Map<String, dynamic>) continue;
          final next = ExitIpReport.parse(data, source: source);
          if (!current()) return;
          final type = InternetAddress(next.ip).type;
          if (type != family && source != 'CheckIP') continue;
          if (type == InternetAddressType.IPv6) {
            if (ipv6?.source == 'CheckIP') return;
            ipv6 = next;
          } else {
            ipv4 = next;
          }
          notifyListeners();
          if (source == 'CheckIP') await enrich(next);
          if (family == type) return;
        } catch (_) {
          // The location fallback never inherits another provider's risk flags.
        }
      }
    }

    try {
      await Future.any<void>([
        cancelled.future,
        Future.wait([
          probe(InternetAddressType.IPv4, [
            ('https://checkip.com/json', 'CheckIP'),
            ('https://api.ipquery.io/?format=json', 'IPQuery'),
            ('https://api.ipify.org?format=json', 'ipify'),
            ('https://api-ipv4.ip.sb/geoip', 'IP.SB'),
          ]),
          probe(InternetAddressType.IPv6, [
            ('https://api-ipv6.ip.sb/geoip', 'IP.SB'),
            ('https://api6.ipify.org?format=json', 'ipify'),
          ]),
        ]).then<void>((_) {}),
      ]);
      if (current()) {
        failed = report == null;
        _lastAttempt = _now();
        if (failed) _retry = Timer(const Duration(seconds: 30), refresh);
      }
    } finally {
      deadline.cancel();
      if (identical(_cancel, cancelled)) _cancel = null;
      client.close(force: true);
      if (identical(_client, client)) _client = null;
      if (current()) {
        finished = true;
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    AppLifecycle.instance.active.removeListener(_lifecycle);
    _disposed = true;
    _cancelLookup();
    _generation++;
    _debounce?.cancel();
    _retry?.cancel();
    _subscription?.cancel();
    _client?.close(force: true);
    super.dispose();
  }
}
