import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One reviewed transform per process. The worker has no RPC listener and
/// receives credentials through anonymous pipes only. Closing stdin cancels it.
final class ProfileWorker {
  ProfileWorker._(this._executable);

  @visibleForTesting
  ProfileWorker.forTest(String executable) : this._(executable);

  static Future<ProfileWorker?> installed() async {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return null;
    }
    final executable = File(Platform.resolvedExecutable).uri;
    final extension = Platform.isWindows ? '.exe' : '';
    final legacy = const bool.fromEnvironment('PROFILE_WORKER');
    for (final name in ['arcadia-core', if (legacy) 'profile_worker']) {
      final file = File.fromUri(executable.resolve('$name$extension'));
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        return ProfileWorker._(file.path);
      }
    }
    return null;
  }

  final String _executable;
  Process? _process;
  bool _cancelled = false;
  bool _started = false;

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  Future<String> run(Uint8List module, String request) async {
    const limit = 16 << 20;
    if (_started || _cancelled) throw StateError('Worker closed');
    _started = true;
    if (module.isEmpty || module.length > limit || request.length > limit) {
      throw const FormatException('Oversized transform');
    }
    final bytes = utf8.encode(request);
    if (bytes.length > limit) {
      throw const FormatException('Oversized transform');
    }
    final header = ByteData(8)
      ..setUint32(0, module.length, Endian.little)
      ..setUint32(4, bytes.length, Endian.little);
    final process = await Process.start(_executable, ['--reviewed-stdio-v1']);
    _process = process;
    process.stdin.done.ignore();
    try {
      if (_cancelled) throw StateError('Worker closed');
      process.stdin
        ..add(header.buffer.asUint8List())
        ..add(module)
        ..add(bytes);
      // Wait for the worker to exit before closing its cancellation pipe.
      final (code, text, _, _) = await (
        process.exitCode,
        _readOutput(process.stdout),
        process.stderr.drain<void>(),
        process.stdin.flush(),
      ).wait;
      if (_cancelled) throw StateError('Worker closed');
      if (code == 4) {
        throw const FormatException('Output failed profile validation');
      }
      if (code != 0 || text.isEmpty) {
        throw const FormatException('WASM execution failed');
      }
      return text;
    } finally {
      _process = null;
      process.kill();
      try {
        await process.stdin.close();
      } on IOException {
        // A cancelled worker may have already closed the other end.
      }
    }
  }

  Future<String> _readOutput(Stream<List<int>> stream) async {
    Stream<List<int>> bounded() async* {
      var remaining = 16 << 20;
      await for (final chunk in stream) {
        remaining -= chunk.length;
        if (remaining < 0) {
          cancel();
          throw const FormatException('Oversized output');
        }
        yield chunk;
      }
    }

    return bounded().transform(utf8.decoder).join();
  }
}
