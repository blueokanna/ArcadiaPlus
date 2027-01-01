import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Two loopback CONNECT peers identify the actual route in the HTTP body.
/// Neither peer resolves or connects to the requested destination.
final class RouteProbe {
  RouteProbe._(this.port, this.firstPort, this.secondPort, this._authorities);

  final int port;
  final int firstPort;
  final int secondPort;
  final List<String> _authorities;

  static Future<RouteProbe> bind() async {
    final authorities = <String>[];
    Future<int> endpoint(String label) async {
      // HttpServer parses the CONNECT target as a URI, which fails for
      // numeric authorities such as 223.5.5.5:443. Read the two headers here.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((stream) async {
        String? start;
        try {
          final lines = ascii.decoder
              .bind(stream)
              .transform(const LineSplitter());
          await for (final line in lines.timeout(const Duration(seconds: 5))) {
            if (line.isNotEmpty) {
              start ??= line;
              continue;
            }
            if (start != null && start.startsWith('CONNECT ')) {
              final match = RegExp(r'^CONNECT (\S+) HTTP/1\.1$')
                  .firstMatch(start);
              expect(match, isNotNull, reason: start);
              authorities.add(match![1]!);
              stream.write('HTTP/1.1 200 Connection established\r\n\r\n');
              await stream.flush();
              start = null;
            } else {
              expect(start, 'GET /route HTTP/1.1');
              stream.write(
                'HTTP/1.1 200 OK\r\nContent-Length: ${label.length}\r\nConnection: close\r\n\r\n$label',
              );
              await stream.flush();
              break;
            }
          }
        } finally {
          await stream.close();
        }
      });
      return server.port;
    }

    final first = await endpoint('first');
    final second = await endpoint('second');
    final reservation = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final port = reservation.port;
    await reservation.close();
    return RouteProbe._(port, first, second, authorities);
  }

  /// Issue one request at a time and check its authority as well as its route.
  Future<String> via(
    String host,
    int targetPort, {
    List<String> hops = const [],
  }) async {
    _authorities.clear();
    final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    try {
      final request = await client.getUrl(
        Uri.http('$host:$targetPort', '/route'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 5),
        onTimeout: () =>
            fail('Routing $host:$targetPort timed out, CONNECTs $_authorities'),
      );
      final body = await utf8.decoder.bind(response).join();
      expect(
        response.statusCode,
        200,
        reason: 'Routing $host:$targetPort returned $body',
      );
      expect(_authorities, [...hops, '$host:$targetPort']);
      return body;
    } finally {
      client.close(force: true);
    }
  }
}
