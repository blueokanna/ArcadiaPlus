import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arcadiaplus/src/rust/api.dart';
import 'package:arcadiaplus/src/rust/frb_generated.dart';
import 'package:arcadiaplus/src/services/domain_ruleset_encoder.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';

const _entries = 480000;

void main() {
  test('measure binary provider validation in a fresh process', () async {
    final env = Platform.environment;
    final file = File(env['ARCADIA_RULE_BENCH_FILE']!);
    final mode = env['ARCADIA_RULE_BENCH_MODE'];
    final srs = file.path.endsWith('.srs');
    if (mode == 'generate') {
      if (!srs && !file.path.endsWith('.txt')) {
        throw ArgumentError('The fixture output must end in .srs or .txt');
      }
      await _generateFixture(file, srs: srs);
      return;
    }
    if (!srs && !file.path.endsWith('.mrs')) {
      throw ArgumentError('The binary fixture must end in .srs or .mrs');
    }
    final library = ExternalLibrary.open(env['ARCADIA_RULE_BENCH_DLL']!);
    await RustLib.init(externalLibrary: library);
    addTearDown(RustLib.dispose);

    const behavior = 'domain';
    final validate = srs ? validateSrs : validateMrs;
    final before = ProcessInfo.maxRss;
    final count = switch (mode) {
      'bytes' => await validate(
        bytes: await file.readAsBytes(),
        behavior: behavior,
      ),
      'file' => await validateBinaryRulesFile(
        path: file.absolute.path,
        behavior: behavior,
        srs: srs,
      ),
      _ => throw ArgumentError('Use generate, bytes or file'),
    };
    final peak = ProcessInfo.maxRss;
    expect(count, _entries);
    final report = jsonEncode({
      'mode': mode,
      'entries': count,
      'sizeBytes': file.lengthSync(),
      'beforeBytes': before,
      'peakBytes': peak,
    });
    stdout.writeln('ARCADIA_RULE_RSS $report');
  });
}

Future<void> _generateFixture(File target, {required bool srs}) async {
  final scratch = await target.parent.createTemp('arcadia-rule-fixture-');
  try {
    final source = File('${scratch.path}/domains.txt');
    final output = source.openSync(mode: FileMode.write);
    final random = Random(2405);
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
    try {
      for (var start = 0; start < _entries; start += 4096) {
        final block = StringBuffer();
        for (var i = start; i < min(start + 4096, _entries); i++) {
          if (srs) block.write('full:');
          for (var j = 0; j < 32; j++) {
            block.write(alphabet[random.nextInt(alphabet.length)]);
          }
          block.writeln('.rules.test');
        }
        output.writeStringSync(block.toString());
      }
    } finally {
      output.closeSync();
    }
    if (srs) {
      final binary = File('${scratch.path}/domains.srs');
      await encodeDomainRules(source, binary, _entries);
      await binary.copy(target.path);
    } else {
      await source.copy(target.path);
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}
