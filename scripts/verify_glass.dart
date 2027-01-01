import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/providers/navigation_preferences.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/adaptive_scaffold.dart';
import 'package:arcadiaplus/src/widgets/glass_surface.dart';
import 'package:flutter/foundation.dart' show listEquals;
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
  RenderBackdropFilter? barFilter;
  final sigma = const NavigationAppearance().blur;
  final plainBlur = ui.ImageFilter.blur(
    sigmaX: sigma,
    sigmaY: sigma,
    tileMode: ui.TileMode.clamp,
  );
  final indicatorBlur = ui.ImageFilter.blur(
    sigmaX: sigma * .5,
    sigmaY: sigma * .5,
    tileMode: ui.TileMode.clamp,
  );
  void inspect(Element node, bool inLens) {
    final widget = node.widget;
    if (widget.key == const ValueKey('floating-navigation')) {
      bar = node.findRenderObject() as RenderBox;
    }
    if (widget is BackdropFilter) {
      final filter = node.findRenderObject() as RenderBackdropFilter;
      if (inLens) {
        // A Gaussian fallback may be visible while the shader loads.
        if (!supported || filter.filterConfig.filter != indicatorBlur) {
          refraction = filter;
          lens = true;
        }
      } else if (filter.filterConfig.filter == plainBlur) {
        blur = true;
      } else {
        barFilter = filter;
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
    if (bar != null && blur && lens && (!supported || barFilter != null)) {
      break;
    }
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
  final cache = PaintingBinding.instance.imageCache;
  final scrolling = [first];
  // Scroll before testing the constrained cache and OS pressure separately.
  const scrollRss = 230000000;
  for (var step = 1; step <= 20; step++) {
    AppMemoryPolicy.sample(cache, scrollRss);
    scroll.jumpTo(step * 8.0);
    scrolling.add(await redMinusBlue());
    if (!(refraction?.attached ?? false) ||
        (supported && !(barFilter?.attached ?? false))) {
      throw StateError('A glass layer was replaced at step $step');
    }
  }
  final second = scrolling.last;
  if ((first - second).abs() < 30) {
    throw StateError('Backdrop did not follow scrolling ($first, $second)');
  }
  // Move a color boundary through the curved rim. Reversing the two colors
  // separates displacement of the backdrop from a fixed white highlight.
  Future<int> displacement(RenderBackdropFilter filter) async {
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
    return count;
  }

  final displacedPixels = supported ? await displacement(refraction!) : null;
  final capsulePixels = supported ? await displacement(barFilter!) : null;
  Future<void> expectSolid(String stage) async {
    await binding.endOfFrame;
    if (refraction!.attached || (barFilter?.attached ?? false)) {
      throw StateError('Glass filters still attached during $stage');
    }
    blur = lens = false;
    barFilter = null;
    boundary.currentContext!.visitChildElements((node) => inspect(node, false));
    if (blur || lens || barFilter != null) {
      throw StateError('Unexpected backdrop filter during $stage');
    }
  }

  Future<int> expectRecovery(String stage) async {
    scroll.jumpTo(0);
    deadline.reset();
    do {
      blur = lens = false;
      barFilter = null;
      await binding.endOfFrame;
      boundary.currentContext!.visitChildElements(
        (node) => inspect(node, false),
      );
      if (blur && lens && (!supported || barFilter != null)) break;
      if (deadline.elapsed > const Duration(seconds: 5)) {
        throw StateError('Glass not restored after $stage');
      }
    } while (true);
    final recovered = await redMinusBlue();
    if ((recovered - first).abs() > 2) {
      throw StateError('Glass changed after $stage ($first, $recovered)');
    }
    return recovered;
  }

  Future<void> expectSharedBackdrop(int rss) async {
    AppMemoryPolicy.sample(cache, rss);
    deadline.reset();
    do {
      await binding.endOfFrame;
      blur = lens = false;
      barFilter = null;
      boundary.currentContext!.visitChildElements(
        (node) => inspect(node, false),
      );
      if (!blur || lens) {
        throw StateError('Expected only the capsule to filter at RSS $rss');
      }
      // The OS warning destroyed the shader. Blur must be visible on the
      // first frame, while loading the new lens can take another frame.
      if (!supported || barFilter != null) return;
    } while (deadline.elapsed < const Duration(seconds: 5));
    throw StateError('Capsule refraction did not resume at RSS $rss');
  }

  await expectSharedBackdrop(370000000);
  await expectSharedBackdrop(scrollRss);
  AppMemoryPolicy.sample(cache, 210000000);
  final afterRss = await expectRecovery('critical RSS');
  AppMemoryPolicy.sample(cache, null, pressure: true);
  await expectSolid('OS pressure');
  AppMemoryPolicy.sample(cache, 280000000);
  await expectSolid('first quiet sample');
  await expectSharedBackdrop(280000000);
  AppMemoryPolicy.sample(cache, 210000000);
  final recovered = await expectRecovery('OS pressure');
  AppMemoryPolicy.sample(cache, 100000000);
  final finishes = await _verifyFinishes(indicator: false);
  scroll.dispose();
  router.dispose();
  return {
    'displacedRimPixels': ?displacedPixels,
    'displacedCapsulePixels': ?capsulePixels,
    'blur': blur,
    'lens': lens,
    'shaderSupported': supported,
    'redMinusBlue': [first, second],
    'scrollAtSimulatedRssBytes': scrollRss,
    'sharedBackdropAtSimulatedRssBytes': [370000000, scrollRss, 280000000],
    'afterRssRedMinusBlue': afterRss,
    'scrollRedMinusBlue': scrolling,
    'recoveredRedMinusBlue': recovered,
    'finishes': finishes,
    'indicator': await _verifyFinishes(indicator: true),
  };
}

/// The same two-colour edge is rendered through each material. A blur must
/// soften the edge, a tint may change its colour, and a solid surface must
/// block the background completely. No text or icons enter the sample area.
Future<Map<String, Object>> _verifyFinishes({required bool indicator}) async {
  final boundary = GlobalKey();
  final style = ValueNotifier(
    const NavigationAppearance(effect: NavigationEffect.gaussian, blur: 0),
  );
  final horizontalEdge = ValueNotifier<({bool reversed, int row})?>(null);
  const red = Color(0xffce6150);
  const blue = Color(0xff386fcb);
  // A standalone image the size of the lens hides screen-space sampling bugs.
  // Place the same finish near the bottom of a larger render target.
  const top = 144;
  const height = 88;
  // Keep all colour boundaries within the visible range of the lens.
  const edges = [16, 20, 24, 36, 44, 52, 64, 68, 72];
  final binding = WidgetsBinding.instance;
  runApp(
    MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: boundary,
          child: Padding(
            padding: EdgeInsets.only(top: top.toDouble()),
            child: SizedBox(
              width: 300,
              height: height.toDouble(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ValueListenableBuilder<({bool reversed, int row})?>(
                    valueListenable: horizontalEdge,
                    builder: (_, edge, _) => edge == null
                        ? const Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: ColoredBox(color: red)),
                              Expanded(child: ColoredBox(color: blue)),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                height: edge.row.toDouble(),
                                child: ColoredBox(
                                  color: edge.reversed ? blue : red,
                                ),
                              ),
                              Expanded(
                                child: ColoredBox(
                                  color: edge.reversed ? red : blue,
                                ),
                              ),
                            ],
                          ),
                  ),
                  ValueListenableBuilder<NavigationAppearance>(
                    valueListenable: style,
                    builder: (_, value, child) => indicator
                        ? LiquidIndicator(appearance: value)
                        : GlassSurface(
                            borderRadius: BorderRadius.circular(44),
                            appearance: value,
                            child: child!,
                          ),
                    child: const SizedBox.expand(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await binding.endOfFrame;
  final scene =
      boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  Future<List<int>> sample(NavigationEffect effect, double blur) async {
    horizontalEdge.value = null;
    style.value = NavigationAppearance(effect: effect, blur: blur);
    await binding.endOfFrame;
    final image = await scene.toImage();
    try {
      final bytes = (await image.toByteData())!;
      int chroma(int x, int y) {
        final offset = ((y + top) * image.width + x) * 4;
        return bytes.getUint8(offset) - bytes.getUint8(offset + 2);
      }

      return [
        (chroma(146, 44) - chroma(154, 44)).abs(),
        (chroma(82, 44) - chroma(218, 44)).abs(),
        chroma(98, 26),
        chroma(98, 60),
      ];
    } finally {
      image.dispose();
    }
  }

  final sharp = await sample(NavigationEffect.gaussian, 0);
  final gaussian = await sample(NavigationEffect.gaussian, 16);
  final aeroSharp = await sample(NavigationEffect.aeroGlass, 0);
  final aero = await sample(NavigationEffect.aeroGlass, 16);
  final solid = await sample(NavigationEffect.solid, 16);
  // Compare the location of a sharp edge with the shader disabled/enabled.
  // Swapping colours cancels the fixed tint, glints and gradients. A brightness
  // change alone cannot move the zero crossing of the two measurements.
  Future<List<int>> edgeRows(NavigationEffect effect) async {
    style.value = NavigationAppearance(effect: effect, blur: 0);
    final timeout = Stopwatch()..start();
    do {
      await binding.endOfFrame;
      if (effect != NavigationEffect.liquidGlass) break;
      var ready = false;
      void inspect(Element node) {
        if (node.widget is BackdropFilter) ready = true;
        node.visitChildElements(inspect);
      }

      boundary.currentContext!.visitChildElements(inspect);
      if (ready) break;
      if (timeout.elapsed > const Duration(seconds: 5)) {
        throw StateError('Unblurred lens unavailable');
      }
    } while (true);
    Future<List<int>> scan(int row, bool reverse) async {
      horizontalEdge.value = (row: row, reversed: reverse);
      await binding.endOfFrame;
      final image = await scene.toImage();
      try {
        final bytes = (await image.toByteData())!;
        return List.generate(height, (y) {
          final i = 4 * ((y + top) * image.width + image.width ~/ 2);
          return bytes.getUint8(i) - bytes.getUint8(i + 2);
        });
      } finally {
        image.dispose();
      }
    }

    final result = <int>[];
    for (final row in edges) {
      final forward = await scan(row, false);
      final reversed = await scan(row, true);
      int? crossing;
      for (int y = 2; y < forward.length - 2; y++) {
        if (forward[y - 1] >= reversed[y - 1] && forward[y] < reversed[y]) {
          crossing = y;
          break;
        }
      }
      if (crossing == null) {
        throw StateError(
          'Missing or inverted edge at row $row for ${effect.name}',
        );
      }
      result.add(crossing);
    }
    return result;
  }

  final baseline = await edgeRows(NavigationEffect.gaussian);
  final refracted = ui.ImageFilter.isShaderFilterSupported
      ? await edgeRows(NavigationEffect.liquidGlass)
      : null;
  final liquidSharp = await sample(NavigationEffect.liquidGlass, 0);
  final liquidBlurred = await sample(NavigationEffect.liquidGlass, 16);
  // The supported Liquid indicator refracts the already blurred capsule.
  // Isolated here, its dedicated pass must not apply a second blur.
  final independentLens = indicator && ui.ImageFilter.isShaderFilterSupported;
  if (liquidSharp[0] < 30 ||
      (independentLens
          ? !listEquals(liquidSharp, liquidBlurred)
          : liquidBlurred[0] >= liquidSharp[0] * .6) ||
      liquidBlurred[1] < 30) {
    throw StateError(
      'Unexpected Liquid Glass edge (indicator=$indicator) $liquidSharp, $liquidBlurred',
    );
  }
  if (!listEquals(edges, baseline)) {
    throw StateError('Incorrect unfiltered colour boundaries $baseline');
  }
  if (refracted != null) {
    final centre = edges.indexOf(44);
    final topMoved = refracted.first < edges.first;
    final bottomMoved = refracted.last > edges.last;
    if (!topMoved || !bottomMoved || (refracted[centre] - 44).abs() > 1) {
      throw StateError('Unexpected colour boundary rows $baseline, $refracted');
    }
  }
  // The diagonal Aero highlights tint the two field samples differently.
  // Compare each edge against the same finish with its blur disabled. The
  // distant field must survive while the centre edge softens.
  if (sharp[0] < 30 ||
      gaussian[0] >= sharp[0] * .6 ||
      gaussian[1] < 30 ||
      aeroSharp[0] < 30 ||
      aero[0] >= aeroSharp[0] * .6 ||
      aeroSharp[1] < 16 ||
      (aero[1] - aeroSharp[1]).abs() > 3 ||
      (aero[2] - gaussian[2]).abs() + (aero[3] - gaussian[3]).abs() < 4 ||
      solid[1] > 1) {
    throw StateError(
      'Unexpected glass samples $sharp, $gaussian, $aeroSharp, $aero, $solid',
    );
  }
  return {
    'offsetY': top,
    'localGaussianSigma': indicator ? 8 : 16,
    'dedicatedRefractionOnly': independentLens,
    'columns': [
      'edgeDelta',
      'fieldDelta',
      'upperRedMinusBlue',
      'lowerRedMinusBlue',
    ],
    'gaussianSigma0': sharp,
    'gaussianSigma16': gaussian,
    'aeroSigma0': aeroSharp,
    'aeroSigma16': aero,
    'liquidSigma0': liquidSharp,
    'liquidSigma16': liquidBlurred,
    'solid': solid,
    'sharpEdgeRows': baseline,
    'refractedEdgeRows': ?refracted,
  };
}
