import 'dart:convert';
import 'dart:io';

import 'package:build_tool/src/courierust.dart';
import 'package:build_tool/src/util.dart';
import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart';

/// Exercise the same Courierust copy produced for Android, on the host.
Future<void> main() async {
  final rust = path.absolute('rust');
  final directory = path.absolute('build', 'courierust-tests');
  final settings = loadYaml(
    File(path.join(rust, 'cargokit.yaml')).readAsStringSync(),
  );
  final toolchain = settings['cargo']['release']['toolchain'] as String;
  const target = 'aarch64-linux-android';
  final flags = courierustAndroidFlags(
    manifestDir: rust,
    targetDir: directory,
    toolchain: toolchain,
    target: target,
  );
  const override = 'patch.crates-io.courierust.path=';
  final source =
      jsonDecode(
            flags
                .singleWhere((s) => s.startsWith(override))
                .substring(override.length),
          )
          as String;
  final manifest = File(path.join(source, 'Cargo.toml'));
  final metadata = runCommand('rustup', [
    'run',
    toolchain,
    'cargo',
    ...flags,
    'metadata',
    '--format-version=1',
    '--locked',
    '--offline',
    '--filter-platform',
    target,
    '--manifest-path',
    path.join(rust, 'Cargo.toml'),
  ], stdoutEncoding: utf8);
  final graph = jsonDecode(metadata.stdout as String);
  final packages = graph['packages'] as List;
  final nodes = graph['resolve']['nodes'] as List;
  final tls = packages.singleWhere((p) => p['name'] == 'courierust');
  if (tls['source'] != null ||
      !FileSystemEntity.identicalSync(tls['manifest_path'], manifest.path)) {
    throw StateError('Cargo did not select the tested Courierust source');
  }
  for (final name in ['corduit', 'recurse-x']) {
    final owner = packages.singleWhere((p) => p['name'] == name);
    final node = nodes.singleWhere((n) => n['id'] == owner['id']);
    if (!(node['dependencies'] as List).contains(tls['id'])) {
      throw StateError('$name must use the same Android Courierust source');
    }
  }
  final content = manifest.readAsStringSync();
  const test =
      '[[test]]\nname = "cross_signed"\npath = "tests/cross_signed.rs"\n';
  manifest.writeAsStringSync('$content\n$test');
  for (final name in ['cross_signed.rs', 'cross_signed.pem']) {
    File(
      path.join(rust, 'patches', 'tests', name),
    ).copySync(path.join(source, 'tests', name));
  }
  for (final args in [
    ['--test', 'cross_signed'],
    ['--lib', 'courierust_tls::x509::tests'],
  ]) {
    final process = await Process.start('rustup', [
      'run',
      toolchain,
      'cargo',
      'test',
      '--offline',
      '--manifest-path',
      manifest.path,
      ...args,
    ], mode: ProcessStartMode.inheritStdio);
    exitCode = await process.exitCode;
    if (exitCode != 0) return;
  }
}
