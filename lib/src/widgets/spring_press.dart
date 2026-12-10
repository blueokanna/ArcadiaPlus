import 'package:flutter/widgets.dart';

import '../theme/app_motion.dart';
import 'spring_motion.dart';

class SpringPress extends StatelessWidget {
  const SpringPress({super.key, required this.pressed, required this.child});

  final bool pressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SpringMotion(
    target: pressed && !MediaQuery.disableAnimationsOf(context) ? .97 : 1,
    spring: AppMotion.pressSpring,
    builder: (scale, child) => ScaleTransition(scale: scale, child: child),
    child: child,
  );
}
