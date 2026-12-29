import 'package:flutter/widgets.dart';

import '../utils/app_lifecycle.dart';
import '../utils/animation_utils.dart';

/// A single lifecycle gate for the entire view, including dialogs and overlays.
/// Flutter still schedules frames; this does not add a timer or render engine.
class AppMotionScope extends StatefulWidget {
  const AppMotionScope({super.key, required this.child});
  final Widget child;

  @override
  State<AppMotionScope> createState() => _AppMotionScopeState();
}

class _AppMotionScopeState extends State<AppMotionScope> {
  double _dragDistance = 0;

  bool _onScroll(ScrollNotification event) {
    if (!AnimationUtils.hapticsEnabled ||
        !AppLifecycle.instance.isActive ||
        event is ScrollEndNotification) {
      _dragDistance = 0;
    } else if (event is ScrollStartNotification) {
      _dragDistance = 0;
    } else {
      _dragDistance += switch (event) {
        ScrollUpdateNotification(:final dragDetails, :final scrollDelta)
            when dragDetails != null =>
          scrollDelta?.abs() ?? 0,
        OverscrollNotification(:final dragDetails, :final overscroll)
            when dragDetails != null =>
          overscroll.abs(),
        _ => 0,
      };
      if (_dragDistance >= 72) {
        _dragDistance %= 72;
        AnimationUtils.scrollHaptic();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppLifecycle.instance.visible,
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: widget.child,
    ),
    builder: (context, visible, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          disableAnimations: media.disableAnimations || !visible,
        ),
        child: TickerMode(enabled: visible, child: child!),
      );
    },
  );
}
