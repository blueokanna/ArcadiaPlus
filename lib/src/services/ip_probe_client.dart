import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'android_probe_dns.dart';

typedef IpProbeClientFactory = Dio Function(bool useProxy, int proxyPort);
typedef HttpProbeObservation = ({int? status, Duration elapsed, bool timedOut});

typedef ProbeListener = ({
  String host,
  int port,
  String? user,
  String? password,
});

String localProxyHost(String? listen) => switch (listen) {
  '::' => '::1',
  null || '*' || '0.0.0.0' => '127.0.0.1',
  final host => host,
};

/// One-shot clients are owned and closed by the requesting screen.
Dio createIpProbeClient(
  bool useProxy,
  int proxyPort, {
  ProbeListener? listener,
}) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      headers: {'User-Agent': 'ArcadiaPlus/1.0', 'Connection': 'close'},
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () =>
        createProbeHttpClient(useProxy, proxyPort, listener: listener),
  );
  return dio;
}

HttpClient createProbeHttpClient(
  bool useProxy,
  int proxyPort, {
  ProbeListener? listener,
}) {
  final host = localProxyHost(listener?.host);
  final port = listener?.port ?? proxyPort;
  final authority = Uri(host: host, port: port).authority;
  final client = HttpClient()
    ..findProxy = (_) => useProxy ? 'PROXY $authority' : 'DIRECT';
  if (!useProxy && Platform.isAndroid) {
    client.connectionFactory = AndroidProbeDns().connect;
  }
  if (useProxy && listener?.user != null) {
    client.addProxyCredentials(
      host,
      port,
      '',
      HttpClientBasicCredentials(listener!.user!, listener.password ?? ''),
    );
  }
  return client;
}

/// Measures the first HTTP response on the selected path without buffering its body.
Future<HttpProbeObservation> probeHttpHeaders(
  Dio client,
  Uri endpoint, {
  Duration timeout = const Duration(seconds: 5),
  CancelToken? cancelToken,
}) async {
  final cancel = cancelToken ?? CancelToken();
  final clock = Stopwatch()..start();
  try {
    final response = await client
        .getUri<ResponseBody>(
          endpoint,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (_) => true,
            headers: {HttpHeaders.acceptEncodingHeader: 'identity'},
          ),
        )
        .timeout(timeout);
    final elapsed = clock.elapsed;
    final body = response.data?.stream.listen(null, onError: (Object _) {});
    if (body != null) {
      // Closing the body can finish asynchronously after the headers arrive.
      unawaited(body.cancel().catchError((Object _) {}));
    }
    return (status: response.statusCode, elapsed: elapsed, timedOut: false);
  } on TimeoutException {
    cancel.cancel();
    return (status: null, elapsed: clock.elapsed, timedOut: true);
  } on DioException catch (error) {
    return (
      status: null,
      elapsed: clock.elapsed,
      timedOut:
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout,
    );
  } on IOException {
    // The response stream may close while the route is being replaced.
  }
  return (status: null, elapsed: clock.elapsed, timedOut: false);
}
