import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../services/storage_service.dart' show PetalShape;
import 'spring_motion.dart';

/// A bounded catalogue keeps polygon matching out of the frame callback.
enum ExpressiveShapePair { selection, empty, activity }

final _morphs = <ExpressiveShapePair, Morph>{};
Morph _morphFor(ExpressiveShapePair pair) => _morphs.putIfAbsent(
  pair,
  () => switch (pair) {
    ExpressiveShapePair.selection => Morph(
      MaterialShapes.square,
      MaterialShapes.cookie4Sided,
    ),
    ExpressiveShapePair.empty => Morph(
      MaterialShapes.clover4Leaf,
      MaterialShapes.cookie9Sided,
    ),
    ExpressiveShapePair.activity => Morph(
      MaterialShapes.diamond,
      MaterialShapes.softBurst,
    ),
  },
);

RoundedPolygon _petal(PetalShape shape) => switch (shape) {
  PetalShape.flower => MaterialShapes.flower,
  PetalShape.clover8 => MaterialShapes.clover8Leaf,
  PetalShape.cookie12 => MaterialShapes.cookie12Sided,
  PetalShape.clover4 => MaterialShapes.clover4Leaf,
};

// The final morph returns to the first polygon. A full revolution takes the
// same time as one complete sequence, with no angular reset between pairs.
final _petals = <PetalShape, _PetalMorph>{};

/// Morph matches the same control points for every frame of a transition.
/// Store their endpoints once, avoiding a new list and Cubic per segment on
/// every tick of both the wallpaper and its preview.
class _PetalMorph {
  _PetalMorph._(this._start, this._delta);

  factory _PetalMorph(PetalShape shape) {
    const shapes = PetalShape.values;
    final pair = Morph(
      _petal(shape),
      _petal(shapes[(shape.index + 1) % shapes.length]),
    );
    Float64List coordinates(double t) {
      final cubics = pair.asCubics(t);
      final points = Float64List(2 + 6 * cubics.length);
      points[0] = cubics.first.anchor0X;
      points[1] = cubics.first.anchor0Y;
      var i = 2;
      for (final cubic in cubics) {
        points[i++] = cubic.control0X;
        points[i++] = cubic.control0Y;
        points[i++] = cubic.control1X;
        points[i++] = cubic.control1Y;
        points[i++] = cubic.anchor1X;
        points[i++] = cubic.anchor1Y;
      }
      return points;
    }

    final start = coordinates(0);
    final delta = coordinates(1);
    for (var i = 0; i < start.length; i++) {
      delta[i] -= start[i];
      start[i] -= .5;
    }
    return _PetalMorph._(start, delta);
  }

  final Float64List _start, _delta;

  Path path(Size size, double blend, double angle) {
    final diameter = size.shortestSide * .9;
    final c = math.cos(angle) * diameter;
    final s = math.sin(angle) * diameter;
    double p(int i) => _start[i] + _delta[i] * blend;
    double x(int i) => size.width / 2 + c * p(i) - s * p(i + 1);
    double y(int i) => size.height / 2 + s * p(i) + c * p(i + 1);
    final result = Path()..moveTo(x(0), y(0));
    for (var i = 2; i < _start.length; i += 6) {
      result.cubicTo(x(i), y(i), x(i + 2), y(i + 2), x(i + 4), y(i + 4));
    }
    return result..close();
  }
}

/// Can share a page/route timeline without allocating a controller per element.
/// Only the clip repaints on a tick; child layout and build stay unchanged.
class ExpressiveShape extends StatelessWidget {
  const ExpressiveShape({
    super.key,
    required this.progress,
    required this.child,
    this.pair = ExpressiveShapePair.selection,
  }) : assert(pair != null),
       petal = null,
       reverse = false;

  const ExpressiveShape.petals({
    super.key,
    required PetalShape shape,
    required this.progress,
    required this.child,
    this.reverse = false,
  }) : petal = shape,
       pair = null;

  final Animation<double> progress;
  final ExpressiveShapePair? pair;
  final PetalShape? petal;
  final bool reverse;
  final Widget child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipPath(
      clipper: petal == null
          ? _ShapeClipper(_morphFor(pair!), progress)
          : _PetalClipper(petal!, progress, reverse),
      child: child,
    ),
  );
}

class _PetalClipper extends CustomClipper<Path> {
  _PetalClipper(this.start, this.progress, this.reverse)
    : super(reclip: progress);
  final PetalShape start;
  final Animation<double> progress;
  final bool reverse;

  @override
  Path getClip(Size size) {
    final turn = progress.value;
    const shapes = PetalShape.values;
    final step = turn * shapes.length;
    final segment = step.floor();
    final shape = shapes[(start.index + segment) % shapes.length];
    final blend = Curves.easeInOutSine.transform(step - segment);
    final angle = 2 * math.pi * turn * (reverse ? -1 : 1);
    final morph = _petals[shape] ??= _PetalMorph(shape);
    return morph.path(size, blend, angle);
  }

  @override
  bool shouldReclip(_PetalClipper oldClipper) =>
      progress != oldClipper.progress ||
      start != oldClipper.start ||
      reverse != oldClipper.reverse;
}

/// An interruptible spatial spring for state changes. Idle list entries allocate
/// no controller. Reduced motion and hidden routes settle immediately.
class AnimatedExpressiveShape extends StatelessWidget {
  const AnimatedExpressiveShape({
    super.key,
    required this.progress,
    required this.child,
    this.pair = ExpressiveShapePair.selection,
  }) : assert(progress >= 0 && progress <= 1);
  final double progress;
  final ExpressiveShapePair pair;
  final Widget child;
  @override
  Widget build(BuildContext context) => SpringMotion(
    target: progress,
    builder: (value, child) =>
        ExpressiveShape(progress: value, pair: pair, child: child),
    child: child,
  );
}

class _ShapeClipper extends CustomClipper<Path> {
  _ShapeClipper(this.morph, this.progress) : super(reclip: progress);
  final Morph morph;
  final Animation<double> progress;
  @override
  Path getClip(Size size) => morph
      .toPath(progress: progress.value.clamp(0, 1))
      .transform(
        (Matrix4.identity()..scaleByDouble(size.width, size.height, 1, 1))
            .storage,
      );
  @override
  bool shouldReclip(_ShapeClipper oldClipper) =>
      oldClipper.morph != morph || oldClipper.progress != progress;
}
