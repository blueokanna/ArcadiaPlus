import 'package:arcadia_expressive/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import 'spring_motion.dart';

/// A bounded catalogue keeps polygon matching out of the frame callback.
enum ExpressiveShapePair { status, selection, empty, activity, petals }

final _morphs = <ExpressiveShapePair, Morph>{};
Morph _morphFor(ExpressiveShapePair pair) => _morphs.putIfAbsent(
  pair,
  () => switch (pair) {
    ExpressiveShapePair.status => Morph(
      MaterialShapes.cookie6Sided,
      MaterialShapes.cookie9Sided,
    ),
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
    ExpressiveShapePair.petals => Morph(
      MaterialShapes.flower,
      MaterialShapes.clover8Leaf,
    ),
  },
);

/// Can share a page/route timeline without allocating a controller per element.
/// Only the clip repaints on a tick; child layout and build stay unchanged.
class ExpressiveShape extends StatelessWidget {
  const ExpressiveShape({
    super.key,
    required this.progress,
    required this.child,
    this.pair = ExpressiveShapePair.selection,
  });
  final Animation<double> progress;
  final ExpressiveShapePair pair;
  final Widget child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipPath(
      clipper: _ShapeClipper(_morphFor(pair), progress),
      child: child,
    ),
  );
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
