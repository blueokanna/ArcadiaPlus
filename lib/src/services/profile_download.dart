import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'maintenance_http.dart';

/// Bounds decoded response bytes, including chunked/compressed subscriptions.
/// Closing the owned client also cancels a timed-out request or response stream.
abstract final class ProfileDownload {
  static const maxBytes = 16 * 1024 * 1024;
  static const timeout = Duration(seconds: 30);

  static Future<http.Response> get(
    Uri uri, {
    http.Client Function()? clientFactory,
    int byteLimit = maxBytes,
    Duration deadline = timeout,
  }) async {
    if (!_validUrl(uri)) {
      throw const FormatException(
        'Subscription URL must use HTTP or HTTPS without embedded credentials',
      );
    }
    if (byteLimit <= 0) throw ArgumentError.value(byteLimit, 'byteLimit');
    final client = (clientFactory ?? MaintenanceHttp.client)();
    try {
      return await (() async {
        final response = await _getFollowingRedirects(client, uri);
        if (response.statusCode != 200) {
          throw http.ClientException(
            'Subscription request failed (${response.statusCode})',
          );
        }
        if ((response.contentLength ?? 0) > byteLimit) {
          throw const FormatException('Subscription exceeds the size limit');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (chunk.length > byteLimit - bytes.length) {
            throw const FormatException('Subscription exceeds the size limit');
          }
          bytes.add(chunk);
        }
        return http.Response.bytes(
          bytes.takeBytes(),
          response.statusCode,
          headers: response.headers,
        );
      })().timeout(deadline);
    } finally {
      client.close();
    }
  }

  static bool _validUrl(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.authority.contains('@');

  static Future<http.StreamedResponse> _getFollowingRedirects(
    http.Client client,
    Uri uri,
  ) async {
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await client.send(request);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      await response.stream.listen((_) {}).cancel();
      final location = response.headers['location'];
      if (location == null || redirects == 5) break;
      final next = uri.resolve(location);
      if (!_validUrl(next) ||
          (uri.scheme == 'https' && next.scheme != 'https')) {
        throw const FormatException('Subscription redirect is unsafe');
      }
      uri = next;
    }
    throw const FormatException('Subscription redirect could not be resolved');
  }
}
