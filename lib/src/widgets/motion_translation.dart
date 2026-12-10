import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Animation ticks update the paint transform directly. Hit tests and
/// accessibility use the same transform, including after a resize.
class MotionTranslation extends SingleChildRenderObjectWidget {
  const MotionTranslation({
    super.key,
    required this.position,
    this.fractional = false,
    required super.child,
  });

  final Animation<Offset> position;
  final bool fractional;

  @override
  RenderFractionalTranslation createRenderObject(BuildContext context) =>
      _RenderMotionTranslation(position, fractional);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderFractionalTranslation renderObject,
  ) {
    (renderObject as _RenderMotionTranslation).updateMotion(
      position,
      fractional,
    );
  }
}

class _RenderMotionTranslation extends RenderFractionalTranslation {
  _RenderMotionTranslation(this._position, this._fractional)
    : super(translation: Offset.zero);

  Animation<Offset> _position;
  bool _fractional;

  void updateMotion(Animation<Offset> position, bool fractional) {
    if (_position != position) {
      if (attached) _position.removeListener(_sync);
      _position = position;
      if (attached) _position.addListener(_sync);
    }
    _fractional = fractional;
    _sync();
  }

  void _sync() {
    final offset = _position.value;
    if (_fractional) {
      translation = offset;
    } else if (hasSize) {
      translation = Offset(
        size.width == 0 ? 0 : offset.dx / size.width,
        size.height == 0 ? 0 : offset.dy / size.height,
      );
    }
  }

  @override
  void performLayout() {
    super.performLayout();
    _sync();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position.addListener(_sync);
    _sync();
  }

  @override
  void detach() {
    _position.removeListener(_sync);
    super.detach();
  }
}
