import 'package:arcadia_expressive/material.dart';

class DiagnosticPager extends StatelessWidget {
  const DiagnosticPager({
    super.key,
    required this.offset,
    required this.total,
    required this.onChange,
    this.newestLast = false,
  });

  final int offset;
  final int total;
  final bool newestLast;
  final ValueChanged<int> onChange;
  static const size = 20;

  @override
  Widget build(BuildContext context) {
    if (total <= size) return const SizedBox.shrink();
    final first = newestLast ? (total - offset - size).clamp(0, total) : offset;
    final end = newestLast ? total - offset : (offset + size).clamp(0, total);
    final step = newestLast ? -size : size;
    final labels = MaterialLocalizations.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: labels.previousPageTooltip,
          icon: const Icon(Icons.chevron_left),
          onPressed: first == 0 ? null : () => onChange(offset - step),
        ),
        Flexible(
          child: Text(
            labels.pageRowsInfoTitle(first + 1, end, total, false),
            style: Theme.of(context).textTheme.labelLarge,
            textAlign: TextAlign.center,
          ),
        ),
        IconButton(
          tooltip: labels.nextPageTooltip,
          icon: const Icon(Icons.chevron_right),
          onPressed: end >= total ? null : () => onChange(offset + step),
        ),
      ],
    );
  }
}
