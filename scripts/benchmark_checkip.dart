// Compile with `dart compile exe scripts/benchmark_checkip.dart -o <exe>`.
// Run `<exe> <saved HTML> <public IP>` to compare both paths without network I/O.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadiaplus/src/services/checkip.dart';

Iterable<Uint8List> _chunks(Uint8List bytes, int size) sync* {
  for (var i = 0; i < bytes.length; i += size) {
    yield bytes.sublist(i, (i + size).clamp(0, bytes.length));
  }
}

// Retain and decode the entire response as in the original readProbe path.
Future<CheckIpAssessment?> _wholePage(
  Stream<Uint8List> body,
  InternetAddress address,
) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in body) {
    if (data.length + chunk.length > 1536 * 1024) {
      throw const FormatException('IP response too large');
    }
    data.add(chunk);
  }
  final page = utf8.decode(data.takeBytes());
  final marker = page.indexOf('id="__NUXT_DATA__"');
  if (marker < 0) return null;
  final start = page.indexOf('>', marker);
  final end = page.indexOf('</script>', marker);
  if (start < 0 || end <= start) return null;
  return CheckIpAssessment.fromSnapshot(
    jsonDecode(page.substring(start + 1, end)),
    address,
  );
}

Record _fields(CheckIpAssessment? value) {
  if (value == null) throw StateError('No matching snapshot');
  return (
    value.asn,
    value.owner,
    value.company,
    value.ipType,
    value.native,
    value.longitude,
    value.latitude,
    value.location,
    value.score,
    value.overall,
    value.level,
    value.confidence,
    value.consensus,
    value.agreement,
    value.sources,
    value.updatedAt,
    value.partial,
    value.networkLabel,
  );
}

const _block = 16384;
const _warmup = 5;
const _count = 50;

Future<void> main(List<String> args) async {
  if (args.length < 2 || args.length > 3 || Platform.script.scheme != 'file') {
    throw ArgumentError('Expected a compiled executable, HTML path and IP');
  }
  final file = File(args.first);
  if (file.lengthSync() > 1536 * 1024) throw StateError('File too large');
  final bytes = file.readAsBytesSync();
  final address = InternetAddress(args[1]);
  Stream<Uint8List> stream(int size) =>
      Stream.fromIterable(_chunks(bytes, size));
  if (args.length == 3) {
    final parse = switch (args.last) {
      'A' => _wholePage,
      'B' => CheckIpAssessment.parse,
      _ => throw ArgumentError('Invalid measurement mode'),
    };
    final samples = <int>[];
    final start = ProcessInfo.currentRss;
    Record? first;
    for (var i = 0; i < _warmup + _count; i++) {
      final watch = Stopwatch()..start();
      final result = await parse(stream(_block), address);
      watch.stop();
      final fields = _fields(result);
      first ??= fields;
      if (first != fields) throw StateError('Inconsistent snapshot fields');
      if (i >= _warmup) samples.add(watch.elapsedMicroseconds);
    }
    final peak = ProcessInfo.maxRss;
    final sorted = samples.toList()..sort();
    stdout.writeln(
      jsonEncode({
        'mode': args.last,
        'p50_us': (sorted[_count ~/ 2 - 1] + sorted[_count ~/ 2]) / 2,
        'initial_rss_bytes': start,
        'peak_rss_bytes': peak,
        'samples_us': samples,
      }),
    );
    return;
  }
  if (Platform.resolvedExecutable == Platform.executable &&
      RegExp(r'[/\\]dart(?:\.exe)?$').hasMatch(Platform.executable)) {
    throw StateError('Compile the benchmark before running it');
  }
  final expected = _fields(await _wholePage(stream(_block), address));
  const sizes = [1, 17, 4095, _block, 65536, 1536 * 1024];
  for (final size in sizes) {
    if (_fields(await CheckIpAssessment.parse(stream(size), address)) !=
        expected) {
      throw StateError('Field mismatch at chunk size $size');
    }
  }
  final runs = <Object?>[];
  for (final mode in 'ABBAABBA'.split('')) {
    final child = await Process.run(Platform.resolvedExecutable, [
      ...args,
      mode,
    ]);
    if (child.exitCode != 0) throw StateError(child.stderr.toString());
    runs.add(jsonDecode(child.stdout as String));
  }
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'dart': Platform.version,
      'os': Platform.operatingSystem,
      'input_bytes': bytes.length,
      'verified_chunk_sizes': sizes,
      'block_bytes': _block,
      'warmup': _warmup,
      'observations': _count,
      'A': 'Whole response UTF-8 and substring',
      'B': 'Streamed snapshot and fused UTF-8/JSON',
      'runs': runs,
    }),
  );
}
