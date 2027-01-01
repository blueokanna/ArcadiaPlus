import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'util.dart';

// Keep the registry and the checked-in lock untouched. Both Corduit and
// RecurseX must resolve the same Courierust package in an Android build.
List<String> courierustAndroidFlags({
  required String manifestDir,
  required String targetDir,
  required String toolchain,
  required String target,
}) {
  final patch = File(
    path.join(manifestDir, 'patches', 'courierust_cross_sign.rs'),
  );
  final manifest = File(path.join(manifestDir, 'Cargo.toml'));
  if (!manifest.existsSync() ||
      !manifest.readAsStringSync().contains('name = "lib-arcadiaplus"')) {
    return const [];
  }
  final lock = File(
    path.join(manifestDir, 'Cargo.lock'),
  ).readAsStringSync().replaceAll('\r\n', '\n');
  const package = 'name = "courierust"\nversion = "1.1.4"\n';
  const registry =
      'source = "registry+https://github.com/rust-lang/crates.io-index"\n'
      'checksum = "433818930985eca7a3cbe6a5dee8e9292720f743fe0565c990f2573acb20ae41"\n';
  if (!lock.contains(package + registry)) {
    // The explicit local-engine build already selects a sibling checkout.
    if (manifest.readAsStringSync().contains('[patch.crates-io]') &&
        lock.contains('$package\n')) {
      return const [];
    }
    throw StateError(
      'Recheck the cross-sign fix against the new Courierust release',
    );
  }
  final metadata = runCommand('rustup', [
    'run',
    toolchain,
    'cargo',
    'metadata',
    '--format-version=1',
    '--locked',
    '--filter-platform',
    target,
    '--manifest-path',
    manifest.absolute.path,
  ], stdoutEncoding: utf8);
  final packages = jsonDecode(metadata.stdout as String)['packages'] as List;
  final crate = packages.singleWhere((e) => e['name'] == 'courierust');
  if (crate['version'] != '1.1.4' ||
      crate['source'] !=
          'registry+https://github.com/rust-lang/crates.io-index') {
    throw StateError('Unexpected Courierust source');
  }
  final source = File(crate['manifest_path'] as String).parent;
  final changes = patch.readAsStringSync().replaceAll('\r\n', '\n');
  final key = sha256
      .convert(utf8.encode('$lock\n$changes'))
      .toString()
      .substring(0, 20);
  final directory = Directory(path.absolute(targetDir, 'courierust-$key'));
  final files = <String, File>{};
  for (final file
      in source
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()) {
    final name = path
        .relative(file.path, from: source.path)
        .replaceAll('\\', '/');
    if (!path.basename(name).startsWith('.cargo')) files[name] = file;
  }
  final hashes = StringBuffer();
  for (final name in files.keys.toList()..sort()) {
    hashes.writeln('${sha256.convert(files[name]!.readAsBytesSync())} $name');
  }
  if (sha256.convert(utf8.encode(hashes.toString())).toString() !=
      '3097dea89a1c521499e84a7f114fa517d4b1a208ed95a8393f167aafed94e27c') {
    throw StateError(
      'Courierust 1.1.4 sources differ from the registry archive',
    );
  }
  void write(String name, List<int> data) {
    final file = File(path.join(directory.path, name));
    if (file.existsSync() &&
        sha256.convert(file.readAsBytesSync()) == sha256.convert(data)) {
      return;
    }
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.$pid.tmp');
    tmp.writeAsBytesSync(data);
    tmp.renameSync(file.path);
  }

  for (final entry in files.entries) {
    var data = entry.value.readAsBytesSync();
    if (entry.key == 'src/courierust_tls/x509.rs') {
      final original = utf8.decode(data).replaceAll('\r\n', '\n');
      const guard = 'if !verified {';
      if (guard.allMatches(original).length != 1) {
        throw StateError('Unexpected Courierust trust decision');
      }
      data = utf8.encode(
        '${original.replaceFirst(guard, 'if !verified && !local_cross_sign_anchor(roots, &certs, now) {')}\n$changes',
      );
    }
    write(path.join('source', entry.key), data);
  }
  write(
    'Cargo.lock',
    utf8.encode(lock.replaceFirst(package + registry, package)),
  );
  String quoted(String file) =>
      jsonEncode(path.join(directory.path, file).replaceAll('\\', '/'));
  return [
    '--config',
    'resolver.lockfile-path=${quoted('Cargo.lock')}',
    '--config',
    'patch.crates-io.courierust.path=${quoted('source')}',
  ];
}
