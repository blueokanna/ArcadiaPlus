import 'dart:io';

import '../utils/bounded_bytes.dart';

/// Profile IDs come from the local catalog, never from display names or URLs.
final _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');

String checkedProfileId(String id) {
  if (!_safeId.hasMatch(id)) throw const FormatException('Invalid profile ID');
  return id;
}

/// The caller publishes a temporary file or a new snapshot only after flush.
Future<void> writeProfileText(File staged, String text) async {
  final file = await staged.open(mode: FileMode.write);
  try {
    await for (final block in utf8Blocks(text)) {
      await file.writeFrom(block);
    }
    await file.flush();
  } finally {
    await file.close();
  }
}
