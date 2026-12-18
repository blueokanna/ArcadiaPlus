import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/glass_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';

/// Exercise the compact layout even on a desktop runner. Only the scene is
/// captured, so the check never reads pixels from other windows.
Future<Map<String, Object>> verifyGlass() async {
  final boundary = GlobalKey();
  final scroll = ScrollController();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => AdaptiveScaffold(
          body: ListView.builder(
            controller: scroll,
            padding: EdgeInsets.zero,
            itemExtent: 160,
            itemCount: 10,
            itemBuilder: (_, i) =>
                ColoredBox(color: i.isEven ? Colors.red : Colors.blue),
          ),
        ),
      ),
    ],
  );
  const size = Size(390, 600);
  runApp(
    MaterialApp.router(
      theme: ThemeData(platform: TargetPlatform.android),
      routerConfig: router,
      builder: (context, child) => Center(
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: size,
              padding: EdgeInsets.zero,
              highContrast: false,
            ),
            child: RepaintBoundary(key: boundary, child: child),
          ),
        ),
      ),
    ),
  );
  final binding = WidgetsBinding.instance;
  final deadline = Stopwatch()..start();
  final supported = ui.ImageFilter.isShaderFilterSupported;
  RenderBox? bar;
  RenderBackdropFilter? refraction;
  var lens = false;
  var blur = false;
  void inspect(Element node, bool inLens) {
    final widget = node.widget;
    if (widget.key == const ValueKey('floating-navigation')) {
      bar = node.findRenderObject() as RenderBox;
    }
    if (widget is BackdropFilter) {
      if (inLens) {
        refraction = node.findRenderObject() as RenderBackdropFilter;
        lens = true;
      } else {
        blur = true;
      }
    }
    node.visitChildElements(
      (child) => inspect(child, inLens || widget is LiquidIndicator),
    );
  }

  do {
    await binding.endOfFrame;
    boundary.currentContext?.visitChildElements((node) => inspect(node, false));
    if (deadline.elapsed > const Duration(seconds: 8)) {
      throw StateError(
        'Glass filters unavailable (blur=$blur, lens=$lens, shader support=$supported)',
      );
    }
    if (bar != null && blur && (!supported || lens)) break;
    await Future<void>.delayed(const Duration(milliseconds: 16));
  } while (true);
  final scene =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final capsule = bar!;
  final sample = capsule.localToGlobal(
    Offset(capsule.size.width * .4, capsule.size.height / 2),
    ancestor: scene,
  );
  Future<int> redMinusBlue() async {
    await binding.endOfFrame;
    final image = await scene.toImage();
    try {
      final bytes = (await image.toByteData())!;
      final offset = 4 * (sample.dy.floor() * image.width + sample.dx.floor());
      return bytes.getUint8(offset) - bytes.getUint8(offset + 2);
    } finally {
      image.dispose();
    }
  }

  final first = await redMinusBlue();
  scroll.jumpTo(160);
  final second = await redMinusBlue();
  if ((first - second).abs() < 30) {
    throw StateError('Backdrop did not follow scrolling ($first, $second)');
  }
  // Move a color boundary through the curved rim. Reversing the two colors
  // separates displacement of the backdrop from a fixed white highlight.
  final filter = refraction;
  int? displacedPixels;
  if (filter != null) {
    final origin = filter.localToGlobal(Offset.zero, ancestor: scene);
    final width = filter.size.width.floor();
    final height = filter.size.height.floor();
    final edge = origin.dy + height * .8;
    Future<List<int>> rim(bool enabled) async {
      filter.enabled = enabled;
      await binding.endOfFrame;
      final image = await scene.toImage();
      try {
        final bytes = (await image.toByteData())!;
        final colors = <int>[];
        for (var y = height * 7 ~/ 10; y < height - 2; y++) {
          for (var x = width ~/ 4; x < width * 3 ~/ 4; x++) {
            final i =
                4 *
                ((origin.dy.floor() + y) * image.width + origin.dx.floor() + x);
            colors.add(bytes.getUint8(i) - bytes.getUint8(i + 2));
          }
        }
        return colors;
      } finally {
        image.dispose();
      }
    }

    Future<List<int>> delta(double offset) async {
      scroll.jumpTo(offset);
      final plain = await rim(false);
      final glass = await rim(true);
      return List.generate(plain.length, (i) => glass[i] - plain[i]);
    }

    final shift = (160 - edge % 160) % 160;
    final a = await delta(shift);
    final b = await delta(shift + 160);
    var count = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] * b[i] < 0 && (a[i] - b[i]).abs() >= 4) count++;
    }
    if (count == 0) {
      throw StateError('No measurable lens displacement');
    }
    displacedPixels = count;
  }
  return {
    'displacedRimPixels': ?displacedPixels,
    'blur': blur,
    'lens': lens,
    'shaderSupported': supported,
    'redMinusBlue': [first, second],
  };
}
