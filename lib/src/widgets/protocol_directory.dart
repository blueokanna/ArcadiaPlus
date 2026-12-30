import 'package:arcadia_expressive/material.dart';

import '../services/config_converter.dart';
import '../theme/app_shapes.dart';

/// Keep each index letter with its first protocol. Subsequent groups can use
/// the remaining line width without a second text measurement pass.
class ProtocolDirectory extends StatelessWidget {
  const ProtocolDirectory({super.key, required this.engineVersion});

  final String engineVersion;

  @override
  Widget build(BuildContext context) {
    final names = ConfigConverter.protocolsFor(engineVersion);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = theme.textTheme.labelLarge!.copyWith(
      color: colors.onSurface,
      fontWeight: FontWeight.w600,
      height: 1.3,
    );
    final initial = theme.textTheme.labelMedium!.copyWith(
      color: colors.onPrimaryContainer,
      fontWeight: FontWeight.w800,
    );
    final badge = BoxDecoration(
      color: colors.primaryContainer,
      borderRadius: AppShapes.small,
    );
    final tile = BoxDecoration(
      color: colors.surfaceContainerHigh,
      borderRadius: AppShapes.medium,
    );
    final entries = <Widget>[];
    String? previous;
    for (final name in names) {
      final letter = name[0].toUpperCase();
      final first = letter != previous;
      previous = letter;
      final text = Text(name, style: label);
      entries.add(
        Container(
          decoration: tile,
          padding: EdgeInsetsDirectional.fromSTEB(first ? 4 : 10, 4, 10, 4),
          constraints: const BoxConstraints(minHeight: 30),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (first)
                ExcludeSemantics(
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    constraints: const BoxConstraints(
                      minWidth: 22,
                      minHeight: 22,
                    ),
                    decoration: badge,
                    child: Text(letter, style: initial),
                  ),
                ),
              Flexible(child: text),
            ],
          ),
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: AppShapes.extraLarge,
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: entries,
      ),
    );
  }
}
