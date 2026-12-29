import 'dart:io' show InternetAddress, InternetAddressType;

/// The optional dashboard API is independent of the HTTP and SOCKS listeners.
/// Corduit accepts a socket address or a bare port, with a bearer token on
/// every interface, including loopback.
abstract final class ExternalController {
  static bool validSecret(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.codeUnits.every((unit) => unit >= 0x21 && unit <= 0x7e);

  static String? address(Object? value) {
    if (value is! String && value is! int) return null;
    final raw = value.toString().trim();
    final separator = raw.lastIndexOf(':');
    final port = raw.substring(separator + 1);
    if (!RegExp(r'^[0-9]{1,5}$').hasMatch(port) || int.parse(port) > 65535) {
      return null;
    }
    if (separator <= 0) return raw;
    final host = raw.substring(0, separator);
    if (host.toLowerCase() == 'localhost') return '127.0.0.1:$port';
    final v6 = host.startsWith('[') && host.endsWith(']');
    final ip = InternetAddress.tryParse(
      v6 ? host.substring(1, host.length - 1) : host,
    );
    if (ip == null ||
        ip.address.contains('%') ||
        v6 != (ip.type == InternetAddressType.IPv6)) {
      return null;
    }
    return v6 ? '[${ip.address}]:$port' : '${ip.address}:$port';
  }
}
