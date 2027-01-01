import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'android_probe_dns.dart';

/// Application downloads can start before a tunnel exists, including at boot.
/// Apply the Android DNS policy to each dial, including redirects and retries.
abstract final class MaintenanceHttp {
  static HttpClient _androidClient() =>
      HttpClient()..connectionFactory = AndroidProbeDns.connectMaintenance;

  static http.Client client() =>
      Platform.isAndroid ? IOClient(_androidClient()) : http.Client();

  static http.Client directClient() => IOClient(
    (Platform.isAndroid ? _androidClient() : HttpClient())
      ..findProxy = (_) => 'DIRECT',
  );

  static Dio dio() {
    final client = Dio();
    if (Platform.isAndroid) {
      client.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: _androidClient,
      );
    }
    return client;
  }
}
