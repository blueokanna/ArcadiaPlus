import 'package:arcadia_expressive/material.dart';
import 'package:country_flags/country_flags.dart';

/// The original name remains the identifier used by the proxy engine.
({String name, String? countryCode}) proxyRegionLabel(String name) {
  final flag = _flagPair.firstMatch(name);
  if (flag != null) {
    final code = String.fromCharCodes(
      flag.group(0)!.runes.map((rune) => rune - 0x1F1E6 + 0x41),
    );
    final label = name.replaceRange(flag.start, flag.end, '').trim();
    return (name: label.isEmpty ? code : label, countryCode: code);
  }
  final prefix = _regionPrefix.firstMatch(name.trimLeft())?.group(1);
  return (name: name, countryCode: prefix == 'UK' ? 'GB' : prefix);
}

final _flagPair = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);
final _regionPrefix = RegExp(r'^([A-Z]{2})(?=[\s\u3400-\u9fff·|_\-])');

class RegionFlag extends StatelessWidget {
  const RegionFlag({
    super.key,
    required this.countryCode,
    required this.fallback,
  });

  final String? countryCode;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final code = countryCode;
    if (code == null) return fallback;
    return ExcludeSemantics(
      child: CountryFlag.fromCountryCode(
        code,
        theme: const ImageTheme(width: 22, height: 15),
        fallback: fallback,
      ),
    );
  }
}
