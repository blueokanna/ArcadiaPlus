import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;

import '../utils/bounded_bytes.dart';
import '../utils/serial_task_queue.dart';
import 'maintenance_http.dart';
import 'profile_download.dart';
import 'subscription_content.dart';

final class _ProfileUpload extends http.BaseRequest {
  _ProfileUpload(Uri resource, this._source, int length)
    : super('PUT', resource) {
    contentLength = length;
  }

  final String _source;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(utf8Blocks(_source));
  }
}

/// One HTTPS document. Authentication and the revision stay in this session.
/// Preserve the original configuration dialect for the local profile editor.
final class ProfileWebDav {
  final Uri _resource;
  final String? _authorization;
  final http.Client Function() _client;
  final _requests = SerialTaskQueue();
  String? _revision;
  bool get canReplace => _revision != null;

  ProfileWebDav._(this._resource, this._authorization, this._client);

  factory ProfileWebDav(
    String url, {
    String username = '',
    String secret = '',
    http.Client Function()? clientFactory,
  }) {
    final uri = ProfileDownload.parseAddress(url);
    if (uri.scheme != 'https' ||
        uri.hasFragment ||
        uri.path.isEmpty ||
        uri.path.endsWith('/')) {
      throw const FormatException('Expected an HTTPS document URL');
    }
    final basic = username.isNotEmpty;
    if ((basic && (username.contains(':') || secret.isEmpty)) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch('$username$secret') ||
        (!basic &&
            secret.isNotEmpty &&
            !RegExp(r'^[A-Za-z0-9._~+/-]+=*$').hasMatch(secret)) ||
        utf8.encode('$username$secret').length > 4096) {
      throw const FormatException('Invalid credentials');
    }
    final auth = basic
        ? 'Basic ${base64Encode(utf8.encode('$username:$secret'))}'
        : secret.isEmpty
        ? null
        : 'Bearer $secret';
    return ProfileWebDav._(uri, auth, clientFactory ?? MaintenanceHttp.client);
  }

  Future<T> _exchange<T>(
    http.BaseRequest request,
    Future<T> Function(http.StreamedResponse) received,
  ) async {
    request.followRedirects = false;
    request.headers['Accept-Encoding'] = 'identity';
    if (_authorization != null) {
      request.headers['Authorization'] = _authorization;
    }
    final client = _client();
    try {
      return await (() async {
        final response = await client.send(request);
        if (request.method == 'GET'
            ? response.statusCode != 200
            : !const {200, 201, 204}.contains(response.statusCode)) {
          throw SubscriptionStatus(response.statusCode);
        }
        return received(response);
      })().timeout(ProfileDownload.timeout);
    } finally {
      client.close();
    }
  }

  Future<String> fetch() => _requests.run(() async {
    _revision = null;
    final (source, tag) = await _exchange(http.Request('GET', _resource), (
      response,
    ) async {
      final text = await ProfileDownload.readText(
        response,
        ProfileDownload.maxBytes,
      );
      return (text, response.headers['etag']);
    });
    // The import screen reports the affected nodes after validation. Only
    // uploads use the stricter policy for sharing a profile with another host.
    final profile = await compute(SubscriptionContent.prepare, source);
    if (tag != null && RegExp(r'^"[\x21\x23-\x7e]*"$').hasMatch(tag)) {
      _revision = tag;
    }
    return profile;
  });

  static (String, int) _prepareUpload(String document) {
    final source = SubscriptionContent.prepareForWebDav(document);
    return (source, utf8Length(source));
  }

  Future<void> store(String document, {bool replace = false}) {
    final revision = _revision;
    return _requests.run(() async {
      if (replace && (revision == null || revision != _revision)) {
        throw StateError('Missing or superseded strong ETag');
      }
      _revision = null;
      final (profile, length) = await compute(_prepareUpload, document);
      final request = _ProfileUpload(_resource, profile, length);
      if (replace) {
        request.headers['If-Match'] = revision!;
      } else {
        request.headers['If-None-Match'] = '*';
      }
      request.headers['Content-Type'] = profile.trimLeft().startsWith('{')
          ? 'application/json'
          : 'application/yaml';
      await _exchange(
        request,
        (response) => response.stream.listen(null).cancel(),
      );
    });
  }
}
