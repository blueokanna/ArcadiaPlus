import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config_converter.dart';
import 'native_core_service.dart';
import 'storage_service.dart';

(String, bool) _policy(Map<String, dynamic> dns) {
  return (jsonEncode(dns), ConfigConverter.dnsNeedsGeoIp(dns));
}

Future<(String, bool)> _readPolicy(
  (PreviewRequest, String, DnsSettings) input,
) async {
  final (request, overrides, settings) = input;
  final data = await StorageService.readPreviewData(request);
  return _policy(
    ConfigConverter.effectiveDns(
      data.source,
      settings,
      overrides: overrides,
      rulesOmitted: data.rulesOmitted,
    ),
  );
}

Future<String> _preparePolicy((String, bool) policy) async {
  if (policy.$2) {
    // Stopped and Root lookups build an independent native resolver. Prepare
    // the same country filter as the router before issuing any query.
    final native = NativeCoreService.instance;
    if (native.isReady) await native.prepareGeoIp();
    if (native.geoIpDatabasePath == null) {
      throw const SocketException('DNS country filter unavailable');
    }
  }
  return policy.$1;
}

/// The configured encrypted resolver could not produce a download address.
final class MaintenanceDnsFailure implements Exception {
  const MaintenanceDnsFailure();
}

/// A dashboard lookup owns one cache. Long-lived download clients instead
/// read the committed policy for every new connection.
final class AndroidProbeDns {
  static const _platform = MethodChannel('com.arcadiaplus/proxy');
  final _addresses = <String, Future<List<InternetAddress>>>{};
  late final _settings = StorageService.instance.getDnsSettings();
  late final _dns = _readDns();
  static ({ProfileFileStamp file, String settings, Future<String> result})?
  _parsing;

  Future<String> _readDns() async {
    final storage = StorageService.instance;
    final id = await storage.getActiveProfileId();
    // Without a profile there is no YAML to parse or send to a worker.
    if (id == null) {
      return _preparePolicy(
        _policy(ConfigConverter.effectiveDns(null, await _settings)),
      );
    }
    final file = await storage.resolvedFileStamp(id);
    if (file == null) throw const SocketException('Missing DNS profile');
    // A cold start can request an update and a dashboard lookup together.
    // Only coalesce identical in-flight work. Re-read committed settings on
    // every new maintenance connection, including redirects.
    final settings = await _settings;
    final key = jsonEncode(settings.toJson());
    final pending = _parsing;
    if (pending != null && pending.settings == key && pending.file == file) {
      return pending.result;
    }
    Future<String> load() async {
      final profile = (await storage.getProfiles())
          .where((p) => p.id == id)
          .firstOrNull;
      final policy = await compute(_readPolicy, (
        file.preview,
        profile?.ruleOverrides ?? '',
        settings,
      ));
      if (await storage.getActiveProfileId() != id ||
          await storage.resolvedFileStamp(id) != file) {
        throw const SocketException('DNS profile changed');
      }
      return _preparePolicy(policy);
    }

    final result = load();
    _parsing = (file: file, settings: key, result: result);
    try {
      return await result;
    } finally {
      if (identical(_parsing?.result, result)) _parsing = null;
    }
  }

  Future<List<InternetAddress>> _resolve(String host, String method) async {
    final response = await _platform.invokeMethod<String>(method, {
      'host': host,
      'dns': await _dns,
    });
    final addresses = response
        ?.split(',')
        .map(InternetAddress.tryParse)
        .nonNulls
        .toList();
    if (addresses == null || addresses.isEmpty) {
      throw const SocketException('Encrypted DNS unavailable');
    }
    return addresses;
  }

  Future<List<InternetAddress>> _lookup(String host, String method) async {
    final literal = InternetAddress.tryParse(host);
    if (literal != null) return [literal];
    if (!(await _settings).requireEncryptedDns) {
      return InternetAddress.lookup(host);
    }
    return _addresses.putIfAbsent(host, () => _resolve(host, method));
  }

  Future<ConnectionTask<Socket>> connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (proxyHost != null || proxyPort != null || uri.scheme != 'https') {
      throw const SocketException('Direct probes require HTTPS');
    }
    return connectProbe(uri, (host) => _lookup(host, 'resolveProbeHost'));
  }

  static Future<ConnectionTask<Socket>> connectMaintenance(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if ((uri.scheme != 'http' && uri.scheme != 'https') ||
        (proxyHost == null) != (proxyPort == null)) {
      throw const SocketException('Invalid HTTP transport');
    }
    // HttpClient handles CONNECT and the end-to-end TLS handshake itself
    // when an HTTP proxy is configured. Only dial the proxy in that case.
    final endpoint = proxyHost == null
        ? uri
        : Uri(scheme: 'http', host: proxyHost, port: proxyPort);
    final dns = AndroidProbeDns();
    if (!(await dns._settings).requireEncryptedDns) {
      // Use the platform resolver and the standard dual-stack connection path.
      // HTTPS still authenticates the subscription host before any request.
      return endpoint.scheme == 'https'
          ? SecureSocket.startConnect(endpoint.host, endpoint.port)
          : Socket.startConnect(endpoint.host, endpoint.port);
    }
    return connectProbe(endpoint, (host) async {
      try {
        return await dns._lookup(host, 'resolveMaintenanceHost');
      } on Exception {
        throw const MaintenanceDnsFailure();
      }
    });
  }
}

/// Dial only the supplied addresses. TLS still authenticates the original
/// hostname. Cancellation during DNS must prevent a subsequent direct dial.
@visibleForTesting
ConnectionTask<Socket> connectProbe(
  Uri uri,
  Future<List<InternetAddress>> Function(String) lookup,
) {
  var cancelled = false;
  Socket? pending;
  ConnectionTask<Socket>? attempt;
  void cancel() {
    cancelled = true;
    attempt?.cancel();
    pending?.destroy();
  }

  Future<Socket> open() async {
    final addresses = await lookup(uri.host);
    for (final address in addresses.take(6)) {
      if (cancelled) break;
      try {
        final task = attempt = await Socket.startConnect(address, uri.port);
        if (cancelled) task.cancel();
        final socket = pending = await task.socket.timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            task.cancel();
            throw const SocketException('Probe connect timed out');
          },
        );
        if (cancelled) {
          socket.destroy();
          break;
        }
        if (uri.scheme == 'http') return socket;
        final secure = await SecureSocket.secure(socket, host: uri.host);
        if (!cancelled) return secure;
        secure.destroy();
      } on SocketException {
        pending?.destroy();
      }
    }
    throw const SocketException('Probe connection unavailable');
  }

  return ConnectionTask.fromSocket(
    open().timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        cancel();
        throw const SocketException('Probe timed out');
      },
    ),
    cancel,
  );
}
