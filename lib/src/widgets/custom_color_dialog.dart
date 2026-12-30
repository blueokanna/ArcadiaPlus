import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_shapes.dart';
import '../utils/animation_utils.dart';

/// Edits an opaque sRGB seed locally. Generating both Material palettes is
/// deferred until the caller commits the returned colour.
class CustomColorDialog extends StatefulWidget {
  const CustomColorDialog({super.key, required this.seed});
  final Color seed;

  static String hex(Color color) =>
      '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  @override
  State<CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<CustomColorDialog> {
  static final _hexPattern = RegExp(r'^#?([0-9a-fA-F]{6})$');
  static final _decimal = RegExp(r'^[0-9]{1,3}$');
  static const _channels = ['R', 'G', 'B'];
  final _hex = TextEditingController();
  final _rgb = List.generate(3, (_) => TextEditingController());
  late Color _color;
  late HSVColor _hsv;
  bool _invalidHex = false;
  bool _invalidRgb = false;
  bool get _valid => !_invalidHex && !_invalidRgb;

  @override
  void initState() {
    super.initState();
    _color = Color(widget.seed.toARGB32() | 0xff000000);
    _hsv = HSVColor.fromColor(_color);
    _syncFields();
  }

  @override
  void dispose() {
    _hex.dispose();
    for (final channel in _rgb) {
      channel.dispose();
    }
    super.dispose();
  }

  // Never replace the active input's selection or its IME composing range.
  void _syncFields({bool editHex = false, bool editRgb = false}) {
    _invalidHex = _invalidRgb = false;
    if (!editHex) _hex.text = CustomColorDialog.hex(_color);
    if (!editRgb) {
      final argb = _color.toARGB32();
      for (var i = 0; i < 3; i++) {
        _rgb[i].text = ((argb >> (16 - 8 * i)) & 255).toString();
      }
    }
  }

  void _fromText(Color color, {required bool hex}) {
    _color = color;
    final hsv = HSVColor.fromColor(color);
    // Grey has no unique hue. Preserve the last hue for the next adjustment.
    _hsv = hsv.saturation == 0 ? hsv.withHue(_hsv.hue) : hsv;
    _syncFields(editHex: hex, editRgb: !hex);
  }

  void _editHex(String text) => setState(() {
    final digits = _hexPattern.firstMatch(text.trim())?.group(1);
    if (digits == null) {
      _invalidHex = true;
      return;
    }
    _fromText(Color(0xff000000 | int.parse(digits, radix: 16)), hex: true);
  });

  void _editRgb(String _) => setState(() {
    var value = 0xff;
    for (final field in _rgb) {
      final text = field.text.trim();
      final channel = _decimal.hasMatch(text) ? int.parse(text) : null;
      if (channel == null || channel > 255) {
        _invalidRgb = true;
        return;
      }
      value = (value << 8) | channel;
    }
    _fromText(Color(value), hex: false);
  });

  void _slide(HSVColor hsv) => setState(() {
    _hsv = hsv;
    _color = hsv.toColor();
    _syncFields();
  });

  void _apply() {
    if (_valid) Navigator.of(context).pop(_color);
  }

  @override
  Widget build(BuildContext context) {
    final strings =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final labels = strings.colourSliders;
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    const insets = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
    const padding = EdgeInsets.fromLTRB(24, 16, 24, 8);
    final width =
        MediaQuery.sizeOf(context).width -
        insets.horizontal -
        padding.horizontal;
    final narrow = width.clamp(0, 352) < 200 * scale;
    final rgb = [
      for (var i = 0; i < 3; i++)
        TextField(
          key: ValueKey('color-${_channels[i]}'),
          controller: _rgb[i],
          keyboardType: TextInputType.number,
          textInputAction: i < 2 ? TextInputAction.next : TextInputAction.done,
          textDirection: TextDirection.ltr,
          onChanged: _editRgb,
          onSubmitted: i < 2 ? null : (_) => _apply(),
          decoration: InputDecoration(
            labelText: _channels[i],
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 14,
            ),
          ),
        ),
    ];
    final swatch = Container(
      key: const ValueKey('color-preview'),
      width: narrow ? double.infinity : 62,
      height: narrow ? 32 : 54,
      decoration: BoxDecoration(
        color: _color,
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: AppShapes.large,
      ),
    );
    final hex = TextField(
      key: const ValueKey('color-hex'),
      controller: _hex,
      textCapitalization: TextCapitalization.characters,
      textDirection: TextDirection.ltr,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: _editHex,
      onSubmitted: (_) => _apply(),
      decoration: InputDecoration(
        labelText: strings.themeHexColor,
        hintText: '#RRGGBB',
        errorText: _invalidHex ? '#RRGGBB' : null,
      ),
    );
    return AlertDialog(
      scrollable: true,
      insetPadding: insets,
      contentPadding: padding,
      title: Text(strings.customThemeColor),
      content: SizedBox(
        width: 352,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (narrow) ...[
              swatch,
              const SizedBox(height: 14),
              hex,
            ] else
              Row(
                spacing: 12,
                children: [
                  swatch,
                  Expanded(child: hex),
                ],
              ),
            const SizedBox(height: 16),
            if (narrow)
              Column(spacing: 12, children: rgb)
            else
              Row(
                spacing: 8,
                children: [for (final field in rgb) Expanded(child: field)],
              ),
            if (_invalidRgb)
              Semantics(
                liveRegion: true,
                child: Text(
                  'RGB 0–255',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            _ColorSlider(
              key: const ValueKey('color-hue'),
              label: labels.hue,
              value: _hsv.hue,
              max: 360,
              colors: const [
                Color(0xffff0000),
                Color(0xffffff00),
                Color(0xff00ff00),
                Color(0xff00ffff),
                Color(0xff0000ff),
                Color(0xffff00ff),
                Color(0xffff0000),
              ],
              onChanged: (hue) => _slide(
                HSVColor.fromAHSV(
                  1,
                  hue,
                  _hsv.saturation == 0 ? 1 : _hsv.saturation,
                  _hsv.value == 0 ? 1 : _hsv.value,
                ),
              ),
            ),
            _ColorSlider(
              label: labels.saturation,
              value: _hsv.saturation,
              colors: [
                _hsv.withSaturation(0).toColor(),
                _hsv.withSaturation(1).toColor(),
              ],
              onChanged: (s) => _slide(_hsv.withSaturation(s)),
            ),
            _ColorSlider(
              label: labels.value,
              value: _hsv.value,
              colors: [Colors.black, _hsv.withValue(1).toColor()],
              onChanged: (v) => _slide(_hsv.withValue(v)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: _valid ? _apply : null,
          child: Text(strings.save),
        ),
      ],
    );
  }
}

class _ColorSlider extends StatelessWidget {
  const _ColorSlider({
    super.key,
    required this.label,
    required this.value,
    required this.colors,
    required this.onChanged,
    this.max = 1,
  });

  final String label;
  final double value, max;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  String _format(double v) =>
      max == 360 ? '${v.round()}°' : '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      children: [
        Row(
          spacing: 6,
          children: [
            Expanded(child: Text(label)),
            ExcludeSemantics(
              child: Text(
                _format(value),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 16,
            trackShape: _ColorTrack(colors),
            thumbColor: Colors.white,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
          ),
          child: Slider(
            value: value,
            max: max,
            semanticFormatterCallback: _format,
            onChangeStart: (_) => AnimationUtils.selectionHaptic(),
            onChanged: onChanged,
          ),
        ),
      ],
    ),
  );
}

/// Paint through the Material slider's own bounds, including in RTL layouts.
class _ColorTrack extends RoundedRectSliderTrackShape {
  const _ColorTrack(this.colors);
  final List<Color> colors;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
    );
    if (rect.isEmpty) return;
    final gradient = LinearGradient(
      begin: AlignmentDirectional.centerStart,
      end: AlignmentDirectional.centerEnd,
      colors: colors,
    );
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()
        ..shader = gradient.createShader(rect, textDirection: textDirection),
    );
    context.canvas.drawCircle(
      thumbCenter,
      11.5,
      Paint()..color = const Color(0xa0000000),
    );
  }
}
