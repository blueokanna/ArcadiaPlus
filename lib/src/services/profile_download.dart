import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/bounded_bytes.dart';
import 'maintenance_http.dart';

final class SubscriptionStatus extends http.ClientException {
  final int status;
  SubscriptionStatus(this.status)
    : super('Subscription request failed ($status)');
}

final class SubscriptionTooLarge extends FormatException {
  const SubscriptionTooLarge() : super('Subscription exceeds the size limit');
}

final class SubscriptionEncoding extends FormatException {
  const SubscriptionEncoding() : super('Expected UTF-8 subscription content');
}

/// Bounds decoded response bytes, including chunked/compressed subscriptions.
/// Closing the owned client also cancels a timed-out request or response stream.
abstract final class ProfileDownload {
  static const maxBytes = 16 * 1024 * 1024;
  static const timeout = Duration(seconds: 30);
  static final _install = RegExp(
    r'^(?:(?:clash|clash-meta|clash-verge|mihomo|surge)://install-config|surge:///install-config|sing-box://import-remote-profile)/?\?',
    caseSensitive: false,
  );
  static final _invalid = RegExp(r'[\x00-\x1f\x7f\\]|%(?![0-9a-fA-F]{2})');

  static bool isSubscription(String text) =>
      RegExp(r'^https?://', caseSensitive: false).hasMatch(text) ||
      _install.hasMatch(text);

  /// Unwrap only explicit subscription imports. Decode the URL once, without
  /// form decoding which would turn a literal '+' in a token into a space.
  static Uri subscriptionAddress(String input) {
    final text = input.trim();
    final prefix = _install.firstMatch(text);
    if (prefix == null) return parseAddress(text);
    const invalid = FormatException('Invalid subscription install link');
    if (text.length > 65536 || _invalid.hasMatch(text)) throw invalid;
    try {
      String? target;
      for (final entry
          in text.substring(prefix.end).split('#').first.split('&')) {
        final separator = entry.indexOf('=');
        if (separator < 1) throw invalid;
        final key = Uri.decodeComponent(entry.substring(0, separator))
            .toLowerCase();
        if (key == 'name' || key == 'title') continue;
        if (key != 'url' || target != null) throw invalid;
        final value = entry.substring(separator + 1);
        target = value.startsWith(RegExp('https?://', caseSensitive: false))
            ? value
            : Uri.decodeComponent(value);
      }
      if (target == null ||
          _install.hasMatch(target) ||
          _invalid.hasMatch(target)) {
        throw invalid;
      }
      return parseAddress(target);
    } on FormatException {
      throw invalid;
    } on ArgumentError {
      throw invalid;
    }
  }

  static Uri parseAddress(String input) {
    // A pasted second line may be a share link with its own credentials.
    // Uri.parse would escape the newline and send both lines to the first host.
    final text = input.trim();
    if (_invalid.hasMatch(text) || text.length > 65536) {
      throw const FormatException('Expected one subscription URL');
    }
    final address = Uri.tryParse(text);
    if (address == null || !_validUrl(address)) {
      throw const FormatException('Invalid subscription URL');
    }
    return address;
  }

  static Future<({String body, Map<String, String> headers})> get(
    Uri uri, {
    http.Client Function()? clientFactory,
    Future<void>? abortTrigger,
    int byteLimit = maxBytes,
    Duration deadline = timeout,
    Map<String, String> providerHeaders = const {},
    void Function(int bytes)? onBytes,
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
        final response = await _getFollowingRedirects(
          client,
          uri.removeFragment(),
          abortTrigger,
          providerHeaders,
        );
        if (response.statusCode != 200) {
          await response.stream.listen((_) {}).cancel();
          throw SubscriptionStatus(response.statusCode);
        }
        return (
          body: await readText(response, byteLimit, onBytes: onBytes),
          headers: response.headers,
        );
      })().timeout(deadline);
    } finally {
      client.close();
    }
  }

  /// Decode across chunk boundaries without retaining the input chunks or
  /// allocating a second contiguous byte array for the complete response.
  static Future<String> readText(
    http.StreamedResponse response,
    int limit, {
    void Function(int bytes)? onBytes,
  }) async {
    if ((response.contentLength ?? 0) > limit) {
      throw const SubscriptionTooLarge();
    }
    final bounded = boundedBytes(
      response.stream,
      limit,
      overflow: const SubscriptionTooLarge(),
      onBytes: onBytes,
    );
    try {
      return await bounded.transform(utf8.decoder).join();
    } on SubscriptionTooLarge {
      rethrow;
    } on FormatException {
      // A decoder exception can include the bytes surrounding the error.
      throw const SubscriptionEncoding();
    }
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
    Future<void>? abortTrigger,
    Map<String, String> providerHeaders,
  ) async {
    final visited = <Uri>{};
    for (var redirects = 0; redirects <= 5; redirects++) {
      if (!visited.add(uri)) break;
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abortTrigger)
            ..followRedirects = false
            ..headers.addAll({
              'User-Agent': 'ArcadiaPlus/1.1 (Clash.Meta compatible)',
              'Accept': 'application/yaml, text/yaml, application/json, text/plain, */*;q=0.5',
            })
            ..headers.addAll(providerHeaders);
      final response = await client.send(request);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      await response.stream.listen((_) {}).cancel();
      final location = response.headers['location'];
      if (location == null ||
          location.trim().isEmpty ||
          redirects == 5 ||
          _invalid.hasMatch(location)) {
        break;
      }
      final Uri next;
      try {
        next = uri.resolve(location).removeFragment();
      } on FormatException {
        throw const FormatException('Invalid subscription redirect');
      }
      if (!_validUrl(next) ||
          (uri.scheme == 'https' && next.scheme != 'https')) {
        throw const FormatException('Subscription redirect is unsafe');
      }
      // A redirect to a CDN must never carry credentials or private headers
      // from the provider, even if a later redirect goes back to its origin.
      if (next.origin != uri.origin) providerHeaders = const {};
      uri = next;
    }
    throw const FormatException('Subscription redirect could not be resolved');
  }
}
