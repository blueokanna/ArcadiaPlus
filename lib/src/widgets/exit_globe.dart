import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';

import '../services/exit_ip_service.dart';
import 'exit_globe_land.dart';

const _radians = math.pi / 180;

/// An orthographic globe. The only animation is direct manipulation in the
/// detail sheet. The dashboard retains one small, static paint layer.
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

  @override
  void didUpdateWidget(ExitGlobe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinates != widget.coordinates) _rotation?.value = 0;
  }

  @override
  void dispose() {
    _rotation?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rotation = widget.interactive
        ? _rotation ??= ValueNotifier(0.0)
        : null;
    final globe = RepaintBoundary(
      child: CustomPaint(
        painter: _GlobePainter(
          coordinates: widget.coordinates,
          rotation: rotation,
          colors: Theme.of(context).colorScheme,
          highContrast: MediaQuery.highContrastOf(context),
        ),
        child: const SizedBox.expand(),
      ),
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
      _lastGrid = _grid(origin, radius, sinLat, cosLat);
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
    if (marker == null) return;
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
    final dot = math.max(2.5, radius * .045);
    _paint
      ..style = PaintingStyle.fill
      ..color = colors.surfaceContainerHighest;
    canvas.drawCircle(point, dot * 2.7, _paint);
    _paint.color = colors.primary;
    canvas.drawCircle(point, dot, _paint);
    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = colors.primary;
    canvas.drawCircle(point, dot * 2.7, _paint);
  }

  Path _grid(Offset origin, double radius, double sinLat, double cosLat) {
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

  @override
  bool shouldRepaint(_GlobePainter old) =>
      old.coordinates != coordinates ||
      old.rotation != rotation ||
      old.colors != colors ||
      old.highContrast != highContrast;
}
