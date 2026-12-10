import 'package:material_ui/material_ui.dart';

ThemeData expressiveTheme(ThemeData theme) => theme.copyWith(
  filledButtonTheme: FilledButtonThemeData(
    variant: StyleVariant.material3Expressive,
    style: theme.filledButtonTheme.style,
  ),
  elevatedButtonTheme: ElevatedButtonThemeData(
    variant: StyleVariant.material3Expressive,
    style: theme.elevatedButtonTheme.style,
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    variant: StyleVariant.material3Expressive,
    style: theme.outlinedButtonTheme.style,
  ),
  iconButtonTheme: IconButtonThemeData(
    variant: StyleVariant.material3Expressive,
    style: theme.iconButtonTheme.style,
  ),
);

class ExpressiveAction extends StatelessWidget {
  const ExpressiveAction({
    super.key,
    required this.onPressed,
    required this.child,
    this.selected = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      sizeVariant: ButtonSizeVariant.medium,
      shapeVariant: selected
          ? ButtonShapeVariant.round
          : ButtonShapeVariant.square,
      minimumSize: const WidgetStatePropertyAll(Size(48, 56)),
    );
    return selected
        ? FilledButton(onPressed: onPressed, style: style, child: child)
        : FilledButton.tonal(onPressed: onPressed, style: style, child: child);
  }
}
