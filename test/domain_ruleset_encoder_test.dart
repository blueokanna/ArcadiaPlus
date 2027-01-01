import 'dart:io';

import 'package:arcadiaplus/src/services/domain_ruleset_encoder.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the portable and Android matchers agree on multi-block domain sets',
    () async {
      final dir = await Directory.systemTemp.createTemp('arcadia-srs-');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/domains');
      final output = File('${dir.path}/domains.srs');
      final stream = source.openWrite();
      for (var i = 0; i < 150000; i++) {
        stream.writeln(switch (i % 7) {
          0 => 'full:x',
          1 => '+.x',
          2 => 'full:${i % 73}.X',
          3 => '+.Z$i.abc.example',
          4 => 'full:_.${i % 28}.x',
          _ => 'full:node-$i.budget.test',
        });
      }
      stream.writeln('+.localhost');
      await stream.close();
      await encodeDomainRules(source, output, 150001);
      final body = zlib.decode((await output.readAsBytes()).sublist(4));
      expect(body.first, 3);
      expect(
        sha256.convert(body).toString(),
        'fe0bf73964b5ae9a40660980ecbe12b4155bfd49562e43ab1bb0d1b645a4d2ce',
      );
    },
  );

  test(
    'equal labels under different parents keep separate child nodes',
    () async {
      final dir = await Directory.systemTemp.createTemp('arcadia-srs-');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/domains');
      final packed = File('${dir.path}/domains.srs');
      await source.writeAsString(
        'full:a\nfull:b\nfull:aa\nfull:ab\nfull:aa\nfull:aba\n',
      );
      await encodeDomainRules(source, packed, 6);
      final doc = zlib.decode((await packed.readAsBytes()).sublist(4));
      // Breadth-first order: root, a, b, aa, ab, ba, aba.
      expect(doc[12], 0x6e);
      expect(doc.sublist(20, 22), [0x1d, 0xa4]);
      expect(doc.sublist(23, doc.length - 2), 'ababaa'.codeUnits);
    },
  );

  test('a short final block only sorts its own keys', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-srs-');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/domains');
    final packed = File('${dir.path}/domains.srs');
    const rows = (1 << 20) ~/ 7;
    await source.writeAsString('${'full:a\n' * rows}full:b\n');
    await encodeDomainRules(source, packed, rows + 1);
    final body = zlib.decode((await packed.readAsBytes()).sublist(4));
    await source.writeAsString('full:a\n');
    await encodeDomainRules(source, packed, 1);
    final single = zlib
        .decode((await packed.readAsBytes()).sublist(4))
        .sublist(1);
    final second = List<int>.of(single)..[single.length - 3] = 98;
    expect(body, [2, ...single, ...second]);
  });

  test('SRS v1 serializes duplicate exact keys and a suffix marker', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-srs-');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/domains');
    final packed = File('${dir.path}/domains.srs');
    await source.writeAsString('full:A\n+.ab\nfull:a\n');
    await encodeDomainRules(source, packed, 3);
    final bytes = await packed.readAsBytes();
    expect(bytes.take(4), [83, 82, 83, 1]);
    // In breadth-first order the five nodes are root, a, b, ba, ba\n.
    // Terminals are 1 and 4. Each node ends its list of edges with a set bit.
    expect(zlib.decode(bytes.sublist(4)), [
      1,
      0,
      2,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0x12,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      1,
      0xac,
      4,
      97,
      98,
      97,
      10,
      255,
      0,
    ]);
  });
}
