import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/app_state_provider.dart';
import '../services/exit_ip_service.dart';
import '../theme/app_motion.dart';
import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';
import '../utils/app_render_policy.dart';
import 'exit_globe_land.dart';

const _radians = math.pi / 180;

/// Land and ocean are cached separately from the exit and traffic animation.
class ExitGlobe extends StatefulWidget {
  const ExitGlobe({
    super.key,
    required this.coordinates,
    this.interactive = false,
  });
  final ExitCoordinates? coordinates;
  final bool interactive;

  @override
  State<ExitGlobe> createState() => _ExitGlobeState();
}

class _ExitGlobeState extends State<ExitGlobe> {
  ValueNotifier<double>? _rotation;
  final _phase = ValueNotifier(0.0);
  Timer? _clock;
  Duration? _interval;
  bool _animate = false;

  @override
  void initState() {
    super.initState();
    AppLifecycle.instance.visible.addListener(_syncClock);
    AppMemoryPolicy.underPressure.addListener(_syncClock);
    AppRenderPolicy.limited.addListener(_syncClock);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        AppMotion.enabled(context) && !MediaQuery.highContrastOf(context);
    _syncClock();
  }

  void _syncClock() {
    final interval =
        !_animate ||
            !AppLifecycle.instance.isVisible ||
            widget.coordinates == null ||
            AppMemoryPolicy.underPressure.value
        ? null
        : AppRenderPolicy.limited.value
        ? AppRenderPolicy.limitedInterval
        : const Duration(milliseconds: 50);
    if (interval == _interval) return;
    _interval = interval;
    _clock?.cancel();
    _clock = null;
    if (interval == null) return;
    // Bound work on high-refresh panels. Skip cached offscreen slivers.
    final start = _phase.value;
    _clock = Timer.periodic(interval, (clock) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final view = View.of(context);
      if (!(box.localToGlobal(Offset.zero) & box.size).overlaps(
        Offset.zero & (view.physicalSize / view.devicePixelRatio),
      )) {
        return;
      }
      _phase.value = (start + clock.tick * interval.inMilliseconds / 2400) % 1;
    });
  }

  @override
  void didUpdateWidget(ExitGlobe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinates != widget.coordinates) _rotation?.value = 0;
    _syncClock();
  }

  @override
  void dispose() {
    _clock?.cancel();
    AppLifecycle.instance.visible.removeListener(_syncClock);
    AppMemoryPolicy.underPressure.removeListener(_syncClock);
    AppRenderPolicy.limited.removeListener(_syncClock);
    _phase.dispose();
    _rotation?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rotation = widget.interactive
        ? _rotation ??= ValueNotifier(0.0)
        : null;
    final rates = context.select<AppStateProvider?, (int, int)>((state) {
      if (state == null || !state.isServiceRunning) return (0, 0);
      final stats = state.trafficStats;
      // Quantise only the graphic. Exact rates remain in the traffic panel.
      int level(BigInt? bytes) => bytes == null || bytes <= BigInt.zero
          ? 0
          : (1 + bytes.bitLength ~/ 8).clamp(1, 4);
      return (level(stats?.downloadSpeed), level(stats?.uploadSpeed));
    });
    final colors = Theme.of(context).colorScheme;
    final land = RepaintBoundary(
      child: CustomPaint(
        painter: _GlobePainter(
          coordinates: widget.coordinates,
          rotation: rotation,
          colors: colors,
          highContrast: MediaQuery.highContrastOf(context),
        ),
        child: const SizedBox.expand(),
      ),
    );
    final globe = Stack(
      fit: StackFit.expand,
      children: [
        land,
        if (widget.coordinates case final coordinates?)
          RepaintBoundary(
            child: CustomPaint(
              painter: _TrafficPainter(
                coordinates,
                rotation,
                _phase,
                colors,
                _animate ? rates : (0, 0),
              ),
            ),
          ),
      ],
    );
    if (rotation == null) return globe;
    void turn(double delta) =>
        rotation.value = (rotation.value + delta) % (2 * math.pi);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            turn(-12 * _radians),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            turn(12 * _radians),
        const SingleActivator(LogicalKeyboardKey.home): () =>
            rotation.value = 0,
      },
      child: Focus(
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (event) => turn(-event.delta.dx * .017),
            child: globe,
          ),
        ),
      ),
    );
  }
}

/// Lazily decode row/column pairs. Store one XYZ triple per land point, so
/// spinning the globe performs no trigonometry per point or image decoding.
final _land = _makeLand();

Float32List _makeLand() {
  final grid = base64Decode(exitGlobeLand);
  final result = Float32List(grid.length ~/ 2 * 3);
  for (var i = 0, j = 0; i < grid.length; i += 2) {
    final latitude = (-88.5 + grid[i] * 3) * _radians;
    final parallel = math.cos(latitude);
    final columns = math.max(1, (120 * parallel).round());
    final longitude = (grid[i + 1] + .5) * 2 * math.pi / columns - math.pi;
    result[j++] = parallel * math.sin(longitude);
    result[j++] = math.sin(latitude);
    result[j++] = parallel * math.cos(longitude);
  }
  return result;
}

class _GlobePainter extends CustomPainter {
  _GlobePainter({
    required this.coordinates,
    required this.rotation,
    required this.colors,
    required this.highContrast,
  }) : super(repaint: rotation);
  final ExitCoordinates? coordinates;
  final ValueNotifier<double>? rotation;
  final ColorScheme colors;
  final bool highContrast;
  final _paint = Paint();
  Float32List? _dots;
  Size? _lastSize;
  Path? _lastGrid;
  ui.Shader? _lastOcean;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = size.center(Offset.zero);
    final radius = size.shortestSide * .45;
    if (radius <= 0) return;
    final marker = coordinates;
    final latitude = ((marker?.latitude ?? 20).clamp(-66, 66) + 9) * _radians;
    final longitude =
        ((marker?.longitude ?? 5) - 20) * _radians + (rotation?.value ?? 0);
    final cosLat = math.cos(latitude), sinLat = math.sin(latitude);
    final cosLon = math.cos(longitude), sinLon = math.sin(longitude);
    final ocean = colors.surfaceContainer;
    final land = colors.onSurfaceVariant;
    if (size != _lastSize) {
      _lastSize = size;
      _lastGrid = _graticule(origin, radius, sinLat, cosLat);
      _lastOcean = highContrast
          ? null
          : RadialGradient(
              center: const Alignment(-.43, -.48),
              radius: .98,
              colors: [
                Color.alphaBlend(
                  colors.primaryContainer.withValues(alpha: .68),
                  ocean,
                ),
                ocean,
                colors.surfaceContainerHigh,
              ],
              stops: const [0, .62, 1],
            ).createShader(Rect.fromCircle(center: origin, radius: radius));
    }
    _paint
      ..style = PaintingStyle.fill
      ..color = ocean
      ..shader = _lastOcean;
    canvas.drawCircle(origin, radius, _paint);
    _paint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = .8
      ..color = land.withValues(alpha: .19);
    canvas.drawCircle(origin, radius, _paint);
    if (!highContrast) {
      canvas.drawCircle(origin, radius + radius * .08, _paint);
    }
    _paint.color = land.withValues(alpha: highContrast ? .3 : .15);
    canvas.drawPath(_lastGrid!, _paint);
    final dots = _dots ??= Float32List(_land.length ~/ 3 * 2);
    var used = 0;
    for (var i = 0; i < _land.length; i += 3) {
      final y = _land[i + 1];
      final z = _land[i + 2] * cosLon + _land[i] * sinLon;
      if (sinLat * y + cosLat * z < .04) continue;
      final x = _land[i] * cosLon - _land[i + 2] * sinLon;
      dots[used++] = origin.dx + radius * x;
      dots[used++] = origin.dy - radius * (cosLat * y - sinLat * z);
    }
    _paint
      ..color = land.withValues(alpha: highContrast ? .96 : .72)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (radius * .027).clamp(1.2, 3.1);
    canvas.drawRawPoints(
      ui.PointMode.points,
      Float32List.sublistView(dots, 0, used),
      _paint,
    );
  }

  @override
  bool shouldRepaint(_GlobePainter old) =>
      old.coordinates != coordinates ||
      old.rotation != rotation ||
      old.colors != colors ||
      old.highContrast != highContrast;
}

class _TrafficPainter extends CustomPainter {
  _TrafficPainter(
    this.marker,
    this.rotation,
    this.phase,
    this.colors,
    this.rates,
  ) : super(repaint: Listenable.merge([rotation, phase]));
  final ExitCoordinates marker;
  final ValueNotifier<double>? rotation;
  final ValueListenable<double> phase;
  final ColorScheme colors;
  final (int, int) rates;
  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final origin = size.center(Offset.zero);
    final radius = size.shortestSide * .45;
    if (radius <= 0) return;
    final latitude = (marker.latitude.clamp(-66, 66) + 9) * _radians;
    final longitude =
        (marker.longitude - 20) * _radians + (rotation?.value ?? 0);
    final sinLat = math.sin(latitude), cosLat = math.cos(latitude);
    final flat = math.cos(marker.latitude * _radians);
    final y = math.sin(marker.latitude * _radians);
    final angle = marker.longitude * _radians - longitude;
    final z = flat * math.cos(angle);
    if (sinLat * y + cosLat * z <= 0) return;
    final point =
        origin +
        Offset(
          radius * flat * math.sin(angle),
          radius * (sinLat * z - cosLat * y),
        );
    // These arcs encode transfer direction and intensity. The only measured
    // geographic position is the exit, so the arcs start or end at the rim.
    void flow(int level, bool inbound, Color ink) {
      for (var i = 0; i < level; i++) {
        final heading = (inbound ? math.pi : 0.0) + (i - (level - 1) / 2) * .46;
        final rim = origin + Offset.fromDirection(heading, radius * .97);
        final control =
            Offset.lerp(point, rim, .46)! +
            Offset(0, (inbound ? -.42 : .42) * radius);
        final path = Path()
          ..moveTo(rim.dx, rim.dy)
          ..quadraticBezierTo(control.dx, control.dy, point.dx, point.dy);
        _paint
          ..color = ink.withValues(alpha: .38)
          ..strokeWidth = 1.1
          ..style = PaintingStyle.stroke;
        canvas.drawPath(path, _paint);
        final progress = (phase.value * 2 + i * .38) % 1;
        final t = inbound ? progress : 1 - progress;
        final position =
            rim * ((1 - t) * (1 - t)) +
            control * (2 * t * (1 - t)) +
            point * (t * t);
        _paint
          ..style = PaintingStyle.fill
          ..color = ink;
        canvas.drawCircle(position, 1.7, _paint);
      }
    }

    flow(rates.$1, true, colors.primary);
    flow(rates.$2, false, colors.tertiary);
    final dot = math.max(2.8, radius * .052);
    final pulse = .5 - .5 * math.cos(2 * math.pi * phase.value);
    _paint
      ..style = PaintingStyle.fill
      ..color = colors.primary.withValues(alpha: .12 + .16 * pulse);
    canvas.drawCircle(point, dot * (2.8 + pulse), _paint);
    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = colors.primary.withValues(alpha: .85 * (1 - phase.value));
    canvas.drawCircle(point, dot * (1.6 + phase.value * 2.6), _paint);
    _paint
      ..style = PaintingStyle.fill
      ..color = colors.surface;
    canvas.drawCircle(point, dot * 1.5, _paint);
    _paint.color = colors.primary;
    canvas.drawCircle(point, dot, _paint);
  }

  @override
  bool shouldRepaint(_TrafficPainter old) =>
      old.marker != marker ||
      old.rotation != rotation ||
      old.phase != phase ||
      old.colors != colors ||
      old.rates != rates;
}

Path _graticule(Offset origin, double radius, double sinLat, double cosLat) {
  final grid = Path();
  void trace(double lat, double lon, bool parallel) {
    var visible = false;
    final steps = parallel ? 60 : 30;
    for (var i = 0; i <= steps; i++) {
      final a = parallel ? lat : (-90 + 6 * i) * _radians;
      final b = parallel ? (6 * i - 180) * _radians : lon;
      final flat = math.cos(a);
      final y = math.sin(a);
      final z = flat * math.cos(b);
      if (sinLat * y + cosLat * z < 0) {
        visible = false;
        continue;
      }
      final x = origin.dx + radius * flat * math.sin(b);
      final py = origin.dy - radius * (cosLat * y - sinLat * z);
      if (visible) {
        grid.lineTo(x, py);
      } else {
        grid.moveTo(x, py);
      }
      visible = true;
    }
  }

  for (var angle = -60; angle <= 60; angle += 30) {
    trace(angle * _radians, 0, true);
    trace(0, angle * _radians, false);
  }
  return grid;
}
