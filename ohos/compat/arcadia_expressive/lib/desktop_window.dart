import 'dart:ui';
import 'package:window_manager/window_manager.dart';

Future<void> configureDesktopWindow(
  String title,
  Size size,
  Size minimum,
) async {
  await windowManager.ensureInitialized();
  final options = WindowOptions(
    title: title,
    size: size,
    minimumSize: minimum,
    center: true,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
}
