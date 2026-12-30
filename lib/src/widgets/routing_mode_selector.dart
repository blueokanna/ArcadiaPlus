import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../services/platform_proxy_service.dart';
import 'expressive_segmented_control.dart';

class RoutingModeSelector extends StatelessWidget {
  const RoutingModeSelector({
    super.key,
    required this.mode,
    this.onChanged,
    this.mobile,
    this.pending = false,
    this.tonal = false,
  });

  final ProxyMode mode;
  final ValueChanged<ProxyMode>? onChanged;
  final bool? mobile;
  final bool pending;
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ExpressiveSegmentedControl<ProxyMode>(
      selected: RoutingModes.restore(mode, mobile: mobile),
      onChanged: onChanged,
      pending: pending,
      tonal: tonal,
      segments: [
        for (final value in RoutingModes.available(mobile: mobile))
          ButtonSegment(
            value: value,
            icon: Icon(switch (value) {
              ProxyMode.rule => Icons.rule_rounded,
              ProxyMode.global => Icons.public_rounded,
              ProxyMode.direct => Icons.alt_route_rounded,
            }),
            label: Text(switch (value) {
              ProxyMode.rule => l10n?.ruleMode ?? 'Rule Mode',
              ProxyMode.global => l10n?.globalProxy ?? 'Global Proxy',
              ProxyMode.direct => l10n?.directModeName ?? 'Direct Mode',
            }, textAlign: TextAlign.center),
          ),
      ],
    );
  }
}
