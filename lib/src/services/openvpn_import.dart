import 'dart:convert';
import 'dart:io';

import '../utils/bounded_bytes.dart';
import 'profile_download.dart';

/// A profile that normally reads credentials from a terminal or a sidecar.
/// A subscription must never be able to select files on this device.
final class OpenVpnLoginRequired extends FormatException {
  final List<String> servers;
  const OpenVpnLoginRequired(this.servers)
    : super('OpenVPN credentials required');
}

final class OpenVpnOptionError extends FormatException {
  final int line;
  const OpenVpnOptionError(this.line) : super('Unsupported OpenVPN directive');
}

/// Read an OpenVPN client document as data. The engine owns certificate
/// verification and the user-space tunnel. The operating system, DNS, routes,
/// external programs and files are outside the authority of a node import.
abstract final class OpenVpnImport {
  static const _inline = {
    'ca': 'ca-cert',
    'cert': 'client-cert',
    'key': 'client-key',
    'tls-auth': 'tls-auth',
    'tls-crypt': 'tls-crypt',
    'auth-user-pass': 'auth-user-pass',
  };
  static final _start = RegExp(
    r'^[ \t]*(?:client|tls-client|dev[ \t]+tun\d*|<ca>)(?:\s|$)',
    multiLine: true,
  );
  static final _remote = RegExp(r'^[ \t]*remote[ \t]+\S+', multiLine: true);
  static final _decimal = RegExp(r'^[0-9]{1,5}$');
  static final _host = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$',
  );
  static final _unsafe = RegExp(r'[\x00-\x1f\x7f]');
  static const _gcm = {'AES-128-GCM', 'AES-256-GCM'};

  static bool matches(String text) =>
      _start.hasMatch(text) && _remote.hasMatch(text);

  static String convert(String input, {String? username, String? password}) {
    const limit = 1 << 20;
    if (input.length > limit || utf8Length(input) > limit) {
      throw const SubscriptionTooLarge();
    }
    final nodes = <({String server, int? port, String? proto})>[];
    final options = <String, dynamic>{};
    final seen = <String>{};
    final blocks = <String>{};
    final requested = <String>{};
    final body = LineSplitter.split(input).take(32769).toList(growable: false);
    if (body.length > 32768) throw const SubscriptionTooLarge();
    var client = false;
    var needsLogin = false;
    var port = 1194;
    var proto = 'udp';
    var line = 0;
    Never reject() => throw OpenVpnOptionError(line);
    int number(String v) {
      if (!_decimal.hasMatch(v)) reject();
      final n = int.parse(v);
      if (n < 1 || n > 65535) reject();
      return n;
    }

    String protocol(String value) => switch (value) {
      'udp' => 'udp',
      'tcp' || 'tcp-client' => 'tcp',
      _ => reject(),
    };
    void once(String key) {
      if (!seen.add(key)) reject();
    }

    void direction(String d) {
      if (d != '0' && d != '1' ||
          options.containsKey('key-direction') &&
              options['key-direction'] != d) {
        reject();
      }
      options['key-direction'] = d;
    }

    for (var i = 0; i < body.length; i++) {
      line = i + 1;
      var text = body[i].trim();
      if (text.isEmpty || text.startsWith('#') || text.startsWith(';')) {
        continue;
      }
      if (text.startsWith('<')) {
        if (text.length < 3) reject();
        final tag = text.substring(1, text.length - 1);
        if (!text.endsWith('>') ||
            !_inline.containsKey(tag) ||
            !blocks.add(tag)) {
          reject();
        }
        final start = i + 1;
        while (++i < body.length && body[i].trim() != '</$tag>') {
          if (body[i].trimLeft().startsWith('<') || body[i].contains('\x00')) {
            reject();
          }
        }
        if (i == body.length || start == i) reject();
        if (tag == 'auth-user-pass') {
          if (i - start != 2) reject();
          options['username'] = body[start];
          options['password'] = body[start + 1];
        } else {
          final block = body.getRange(start, i).join('\n').trim();
          if (block.isEmpty || utf8Length(block) >= 262144) reject();
          options[_inline[tag]!] = '$block\n';
        }
        continue;
      }
      text = text.replaceFirst(RegExp(r'[ \t]+[#;].*$'), '');
      if (text.length > 4096) reject();
      final parts = text.split(RegExp(r'[ \t]+'));
      final option = parts.removeAt(0);
      if (option != 'remote' && option != 'verb') once(option);
      switch ((option, parts)) {
        case ('client', []) || ('tls-client', []):
          client = true;
        case ('dev', [final device])
            when RegExp(r'^tun[0-9]{0,3}$').hasMatch(device):
          break;
        case ('dev-type', ['tun']) || ('remote-cert-tls', ['server']):
          break;
        case ('proto', [final value]):
          proto = protocol(value);
        case ('port' || 'rport', [final value]):
          once('remote-port');
          port = number(value);
        case ('remote', [final server, ...final args]) when args.length <= 2:
          if (nodes.length >= 64 ||
              server.length > 253 ||
              server.contains('%') ||
              (InternetAddress.tryParse(server) == null &&
                  !server.split('.').every(_host.hasMatch))) {
            reject();
          }
          nodes.add((
            server: server,
            port: args.isEmpty ? null : number(args.first),
            proto: args.length == 2 ? protocol(args.last) : null,
          ));
        case ('tun-mtu', [final v]):
          options['mtu'] = number(v);
          if (options['mtu'] < 576 || options['mtu'] > 1500) reject();
        case ('auth-user-pass', []):
          needsLogin = true;
        case ('key-direction', [final d]):
          direction(d);
        case ('auth', [final digest]):
          if (!const {
            'SHA1',
            'SHA256',
            'SHA384',
            'SHA512',
          }.contains(digest.toUpperCase())) {
            reject();
          }
          options['auth'] = digest.toUpperCase();
        case ('cipher' || 'data-ciphers' || 'ncp-ciphers', [final names]):
          final list = names.toUpperCase().split(':');
          if (!list.any(_gcm.contains) ||
              (option == 'cipher' && list.length != 1)) {
            reject();
          }
        case ('tls-version-min', ['1.2']):
          break;
        case ('allow-compression', ['no']):
          break;
        case ('resolv-retry', ['infinite']) ||
            ('verb', [_]) ||
            ('sndbuf', [_]) ||
            ('rcvbuf', [_]) ||
            ('explicit-exit-notify', [_]):
          break;
        case (
          'pull' ||
              'nobind' ||
              'persist-key' ||
              'persist-tun' ||
              'auth-nocache' ||
              'remote-random' ||
              'fast-io' ||
              'explicit-exit-notify' ||
              'mute-replay-warnings',
          [],
        ):
          break;
        case (final key, ['[inline]', ...final flags])
            when _inline.containsKey(key):
          if (flags.isNotEmpty) {
            if (key != 'tls-auth' || flags.length != 1) reject();
            direction(flags.single);
          }
          requested.add(key);
        default:
          reject();
      }
    }
    if (!client ||
        nodes.isEmpty ||
        !blocks.containsAll(requested) ||
        blocks.contains('tls-auth') && blocks.contains('tls-crypt') ||
        options.containsKey('key-direction') && !blocks.contains('tls-auth')) {
      reject();
    }
    if (!blocks.contains('tls-auth')) options.remove('auth');
    if (blocks.contains('cert') != blocks.contains('key')) reject();
    if (needsLogin && !blocks.contains('auth-user-pass')) {
      if (username == null || password == null) {
        throw OpenVpnLoginRequired(nodes.map((n) => n.server).toSet().toList());
      }
      options['username'] = username;
      options['password'] = password;
    }
    for (final field in ['username', 'password']) {
      if (options[field] case final String value) {
        if (value.isEmpty ||
            value.trim() != value ||
            _unsafe.hasMatch(value) ||
            utf8Length(value) > 127) {
          reject();
        }
      }
    }
    if (!blocks.contains('key') && !options.containsKey('username')) {
      reject();
    }
    return _profile(nodes, options, proto, port);
  }

  static String _profile(
    List<({String server, int? port, String? proto})> remotes,
    Map<String, dynamic> options,
    String proto,
    int port,
  ) {
    // Inline keys may be large. Serialize credentials just once and bound
    // expansion before writing the next endpoint into the resulting profile.
    final common = jsonEncode(options);
    final bytes = utf8Length(common);
    final fields = common.substring(1);
    var size = 128;
    final members = <String>[];
    final out = StringBuffer('{"proxies":[');
    for (final (index, remote) in remotes.indexed) {
      final name = 'OpenVPN ${index + 1}';
      final meta = jsonEncode({
        'type': 'openvpn',
        'name': name,
        'server': remote.server,
        'port': remote.port ?? port,
        'proto': remote.proto ?? proto,
      });
      size += bytes + meta.length + name.length + 9;
      if (size > ProfileDownload.maxBytes) throw const SubscriptionTooLarge();
      if (index > 0) out.write(',');
      out.write(meta.substring(0, meta.length - 1));
      out.write(',');
      out.write(fields);
      members.add(name);
    }
    out.write('],"proxy-groups":[{"name":"Proxy","type":"select","proxies":');
    out.write(jsonEncode(members));
    out.write('}],"rules":["MATCH,Proxy"]}');
    return out.toString();
  }
}
