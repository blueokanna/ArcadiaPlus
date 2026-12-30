import 'package:arcadia_expressive/material.dart';

import '../utils/app_render_policy.dart';

/// Motion is measured in time, independent of the display refresh rate.
abstract final class AppMotion {
  static const short = Duration(milliseconds: 160);
  static const standard = Duration(milliseconds: 240);
  static const pageEntrance = Duration(milliseconds: 420);
  static const curve = Curves.easeInOutCubicEmphasized;
  static const standardCurve = Cubic(0.2, 0.0, 0.0, 1.0);
  static const spatialSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 34,
  );
  static const fastSpatialSpring = SpringDescription(
    mass: 1,
    stiffness: 800,
    damping: 36,
  );
  static const pressSpring = SpringDescription(
    mass: 1,
    stiffness: 600,
    damping: 42,
  );

  static bool enabled(BuildContext context) =>
      !MediaQuery.disableAnimationsOf(context) &&
      TickerMode.valuesOf(context).enabled;

  static Duration duration(BuildContext context, [Duration value = standard]) {
    if (!enabled(context)) return Duration.zero;
    return AppRenderPolicy.limited.value && value > short ? short : value;
  }

  /// A zero-duration AnimatedSize may invalidate itself during layout.
  static Widget resize(
    BuildContext context, {
    required Widget child,
    AlignmentGeometry alignment = Alignment.center,
    Curve curve = standardCurve,
  }) => enabled(context)
      ? AnimatedSize(
          duration: standard,
          alignment: alignment,
          curve: curve,
          child: child,
        )
      : child;
}
