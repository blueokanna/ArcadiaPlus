import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'maintenance_http.dart';

final class SubscriptionStatus extends http.ClientException {
  final int status;
  SubscriptionStatus(this.status)
    : super('Subscription request failed ($status)');
}

final class SubscriptionTooLarge extends FormatException {
  const SubscriptionTooLarge() : super('Subscription exceeds the size limit');
}

/// Bounds decoded response bytes, including chunked/compressed subscriptions.
/// Closing the owned client also cancels a timed-out request or response stream.
abstract final class ProfileDownload {
  static const maxBytes = 16 * 1024 * 1024;
  static const timeout = Duration(seconds: 30);

  static Uri parseAddress(String input) {
    // A pasted second line may be a share link with its own credentials.
    // Uri.parse would escape the newline and send both lines to the first host.
    final text = input.trim();
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
      throw const FormatException('Expected one subscription URL');
    }
    final address = Uri.tryParse(text);
    if (address == null || !_validUrl(address)) {
      throw const FormatException('Invalid subscription URL');
    }
    return address;
  }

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
          throw SubscriptionStatus(response.statusCode);
        }
        return http.Response.bytes(
          await readBody(response, byteLimit),
          response.statusCode,
          headers: response.headers,
        );
      })().timeout(deadline);
    } finally {
      client.close();
    }
  }

  static Future<Uint8List> readBody(
    http.StreamedResponse response,
    int limit,
  ) async {
    if ((response.contentLength ?? 0) > limit) {
      throw const SubscriptionTooLarge();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (chunk.length > limit - bytes.length) {
        throw const SubscriptionTooLarge();
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static bool _validUrl(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.port > 0 &&
      uri.port <= 65535 &&
      uri.userInfo.isEmpty &&
      !uri.authority.contains('@');

  static Future<http.StreamedResponse> _getFollowingRedirects(
    http.Client client,
    Uri uri,
  ) async {
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers.addAll({
          'User-Agent': 'ArcadiaPlus/1.1 (Clash.Meta compatible)',
          'Accept': 'application/yaml, text/yaml, application/json, text/plain, */*;q=0.5',
        });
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
