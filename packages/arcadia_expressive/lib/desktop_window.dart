import 'dart:ui';

import 'package:window_manager/window_manager.dart';

Future<void> configureDesktopWindow(
  String title,
  Size size,
  Size minimum,
) async {
  final window = WindowManager.instance.getCurrent();
  if (window == null) throw StateError('No desktop window is attached');
  window.title = title;
  window.setSize(size.toNative(), false);
  window.minimumSize = minimum.toNative();
  window.center();
  window.show();
  window.focus();
}
