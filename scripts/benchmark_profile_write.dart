// Compile to a native executable and run each sample in a fresh process.
// The high-water mark includes startup and input generation. Validation is
// outside the timed interval and does not allocate another complete document.
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/profile_files.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2 ||
      !const {'whole', 'blocks'}.contains(args[0]) ||
      !const {'ascii', 'unicode'}.contains(args[1])) {
    stderr.writeln(
      'Usage: benchmark_profile_write <whole|blocks> <ascii|unicode>',
    );
    exitCode = 64;
    return;
  }
  final directory = await Directory.systemTemp.createTemp('arcadia-write-');
  try {
    final file = File('${directory.path}/staged.yaml');
    const size = 16 << 20;
    final unit = args[1] == 'ascii' ? 'a' : '节点🌍';
    final bytes = utf8.encode(unit).length;
    final text = unit * (size ~/ bytes) + 'x' * (size % bytes);
    final before = ProcessInfo.maxRss;
    final watch = Stopwatch()..start();
    if (args[0] == 'whole') {
      await file.writeAsString(text, flush: true);
    } else {
      await writeProfileText(file, text);
    }
    watch.stop();
    final peak = ProcessInfo.maxRss;
    if (await file.length() != size) throw StateError('Unexpected byte count');
    var offset = 0;
    await for (final part in file.openRead().transform(utf8.decoder)) {
      if (!text.startsWith(part, offset)) throw StateError('Content changed');
      offset += part.length;
    }
    if (offset != text.length) throw StateError('Incomplete document');
    stdout.writeln(
      jsonEncode({
        'mode': args[0],
        'input': args[1],
        'bytes': size,
        'elapsedUs': watch.elapsedMicroseconds,
        'beforeBytes': before,
        'peakBytes': peak,
      }),
    );
  } finally {
    await directory.delete(recursive: true);
  }
}
