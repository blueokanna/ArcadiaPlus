import 'package:arcadia_expressive/material.dart';

import '../services/config_converter.dart';
import '../theme/app_shapes.dart';

/// Connected Material 3 list groups with a shared alphabetical index. Each
/// row sizes itself to its longest label, including scaled protocol variants.
class ProtocolDirectory extends StatelessWidget {
  const ProtocolDirectory({super.key, required this.engineVersion});

  final String engineVersion;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<String>>{};
    for (final protocol in ConfigConverter.protocolsFor(engineVersion)) {
      final initial = protocol[0].toUpperCase();
      (groups[initial] ??= []).add(protocol);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = theme.textTheme.bodyMedium!.copyWith(
      fontWeight: FontWeight.w600,
      height: 1.35,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final scale = scaler.scale(label.fontSize ?? 14) / 14;
    final direction = Directionality.of(context);
    final badgeSize = (34 * scale).clamp(34.0, 54.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final inner = (constraints.maxWidth - 28).clamp(0.0, double.infinity);
        final stacked = inner - badgeSize - gap < 116 * scale;
        final available = stacked ? inner : inner - badgeSize - gap;
        // Keep variants such as MASQUE (CONNECT-UDP) together. A group with
        // long names can use fewer columns than the groups next to it.
        double cellWidth(List<String> names) {
          final painter = TextPainter(
            textDirection: direction,
            textScaler: scaler,
          );
          var minimum = 132 * scale;
          for (final name in names) {
            painter.text = TextSpan(text: name, style: label);
            painter.layout();
            if (painter.width > minimum) minimum = painter.width.ceilToDouble();
          }
          painter.dispose();
          final columns = ((available + gap) / (minimum + gap)).floor().clamp(
            1,
            4,
          );
          return (available - (columns - 1) * gap) / columns;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 3,
          children: [
            for (final group in groups.entries)
              Material(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(group.key == groups.keys.first ? 28 : 6),
                  bottom: Radius.circular(
                    group.key == groups.keys.last ? 28 : 6,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Flex(
                    direction: stacked ? Axis.vertical : Axis.horizontal,
                    spacing: gap,
                    crossAxisAlignment: stacked
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      Semantics(
                        header: true,
                        child: Container(
                          width: badgeSize,
                          constraints: BoxConstraints(minHeight: badgeSize),
                          alignment: Alignment.center,
                          decoration: ShapeDecoration(
                            color: colors.primaryContainer,
                            shape: AppShapes.control,
                          ),
                          child: Text(
                            group.key,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: available,
                        child: _ProtocolNames(
                          names: group.value,
                          width: cellWidth(group.value),
                          gap: gap,
                          style: label,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ProtocolNames extends StatelessWidget {
  const _ProtocolNames({
    required this.names,
    required this.width,
    required this.gap,
    required this.style,
  });

  final List<String> names;
  final double width;
  final double gap;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: gap,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final name in names)
        SizedBox(
          width: width,
          child: Text(name, style: style),
        ),
    ],
  );
}
