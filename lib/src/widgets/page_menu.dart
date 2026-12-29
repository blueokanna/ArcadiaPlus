import 'package:arcadia_expressive/material.dart';

import '../theme/app_shapes.dart';
import '../utils/animation_utils.dart';

/// An anchored menu lives in its page's overlay. TickerMode also withdraws it
/// when the shell keeps the outgoing destination mounted for its transition.
class PageMenu extends StatelessWidget {
  const PageMenu({
    super.key,
    required this.items,
    required this.builder,
    this.enabled = true,
  });

  final List<Widget> items;
  final Widget Function(BuildContext, VoidCallback? toggle, bool open) builder;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled ||
        ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled) {
      return builder(context, null, false);
    }
    final colors = Theme.of(context).colorScheme;
    return MenuAnchor(
      crossAxisUnconstrained: false,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(3),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        minimumSize: const WidgetStatePropertyAll(Size(160, 0)),
        maximumSize: const WidgetStatePropertyAll(Size(264, double.infinity)),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: AppShapes.large),
        ),
      ),
      alignmentOffset: const Offset(0, 4),
      menuChildren: items,
      builder: (context, controller, _) => builder(context, () {
        if (controller.isOpen) {
          controller.close();
        } else {
          AnimationUtils.selectionHaptic();
          controller.open();
        }
      }, controller.isOpen),
    );
  }
}
