// dart compile exe scripts/benchmark_qx.dart -o <exe>
// <exe> <path to Corduit's catalog-corpus.json>
// Each child measures QxFilter.preview with preloaded text. RSS covers the
// entire child, including its Dart runtime, inputs and JSON decoding.
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/qx_filter.dart';
import 'package:crypto/crypto.dart';

const _digest =
    'ab6d93ca956019de26847be0d9616ba880e00bcb6fa8b6a8999a8e0fc6cc824d';
const _warmup = 3;
const _rounds = 20;

Future<void> main(List<String> args) async {
  if (args.length != 1 ||
      RegExp(r'[/\\]dart(?:\.exe)?$').hasMatch(Platform.executable)) {
    throw ArgumentError('Run the compiled executable with catalog-corpus.json');
  }
  if (args.single == '--measure') {
    final rows = jsonDecode(await stdin.transform(utf8.decoder).join()) as List;
    final filters = [
      for (final row in rows)
        (
          url: row[0] as String,
          text: row[2] as String,
          interval: 86400,
          force: 'REJECT',
          fallback: null,
          localOnly: false,
        ),
    ];
    final initial = ProcessInfo.currentRss;
    final samples = <int>[];
    final expected = <String>[];
    for (var run = 0; run < _warmup + _rounds; run++) {
      final watch = Stopwatch()..start();
      final output = filters.map(QxFilter.preview).toList(growable: false);
      watch.stop();
      if (output.length != 17 ||
          output.fold<int>(0, (sum, item) => sum + item.count) != 100052 ||
          output.where((item) => item.providerTarget == 'REJECT').length !=
              13) {
        throw StateError('Unexpected filter coverage');
      }
      for (var i = 0; i < output.length; i++) {
        if (run == 0) expected.add(output[i].document);
        if (output[i].document != expected[i]) {
          throw StateError('Unstable output');
        }
      }
      if (run >= _warmup) samples.add(watch.elapsedMicroseconds);
    }
    final sorted = samples.toList()..sort();
    stdout.writeln(
      jsonEncode({
        'initial_rss_bytes': initial,
        'peak_rss_bytes': ProcessInfo.maxRss,
        'p50_us': (sorted[(_rounds - 1) ~/ 2] + sorted[_rounds ~/ 2]) / 2,
        'p95_us': sorted[(_rounds * .95).ceil() - 1],
        'samples_us': samples,
      }),
    );
    return;
  }
  final bytes = await File(args.single).readAsBytes();
  if (sha256.convert(bytes).toString() != _digest) {
    throw StateError('Unexpected corpus');
  }
  final ids = {
    for (var n = 300; n <= 320; n++)
      if (n <= 310 || n >= 315) 'qx-$n',
  };
  final rows = (jsonDecode(utf8.decode(bytes)) as List)
      .where((row) => ids.contains(row[1]))
      .toList();
  final input = utf8.encode(jsonEncode(rows));
  final runs = <Object?>[];
  for (var i = 0; i < 3; i++) {
    final child = await Process.start(Platform.resolvedExecutable, [
      '--measure',
    ]);
    final output = child.stdout.transform(utf8.decoder).join();
    final errors = child.stderr.transform(utf8.decoder).join();
    child.stdin.add(input);
    await child.stdin.close();
    if (await child.exitCode != 0) throw StateError(await errors);
    runs.add(jsonDecode(await output));
  }
  stdout.writeln(
    jsonEncode({
      'corpus_sha256': _digest,
      'platform': Platform.operatingSystem,
      'dart': Platform.version,
      'warmup': _warmup,
      'rounds': _rounds,
      'filters': 17,
      'rules': 100052,
      'runs': runs,
    }),
  );
}
