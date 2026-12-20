import 'package:arcadia_expressive/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';

/// Platform code supplies the operating state and the only available action.
/// No local optimistic switch state is kept in the presentation layer.
class NetworkCapturePanel extends StatelessWidget {
  const NetworkCapturePanel({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    required this.active,
    this.control,
    this.child,
  });

  final String title, description;
  final IconData icon;
  final bool active;
  final Widget? control, child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final duration = AppMotion.duration(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 3,
      children: [
        AnimatedContainer(
          duration: duration,
          curve: AppMotion.standardCurve,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 14, 16),
          decoration: BoxDecoration(
            color: active ? c.primaryContainer : c.surfaceContainerLow,
            borderRadius: child == null
                ? AppShapes.extraLarge
                : const BorderRadius.vertical(
                    top: Radius.circular(28),
                    bottom: Radius.circular(6),
                  ),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final compact =
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(260);
              final text = active ? c.onPrimaryContainer : c.onSurface;
              final descriptionLabel = Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: active ? text : c.onSurfaceVariant,
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  Row(
                    children: [
                      AnimatedContainer(
                        duration: duration,
                        curve: AppMotion.standardCurve,
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: active ? c.primary : c.secondaryContainer,
                          borderRadius: BorderRadius.circular(active ? 23 : 16),
                        ),
                        child: Icon(
                          icon,
                          color: active ? c.onPrimary : c.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 3,
                          children: [
                            Semantics(
                              container: true,
                              header: true,
                              child: Text(
                                title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: text,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (!compact) descriptionLabel,
                          ],
                        ),
                      ),
                      if (control != null) ...[
                        const SizedBox(width: 8),
                        Semantics(label: title, child: control),
                      ],
                    ],
                  ),
                  if (compact) descriptionLabel,
                ],
              );
            },
          ),
        ),
        if (child != null)
          Material(
            color: c.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(6),
              bottom: Radius.circular(28),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
              child: child,
            ),
          ),
      ],
    );
  }
}
