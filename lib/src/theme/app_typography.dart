import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/platform_utils.dart';

final class AppTypography {
  const AppTypography(this.family, [this.fallback = const []]);

  final String? family;
  final List<String> fallback;

  static const codeFamily = 'Google Sans Code';
  static const bundled = AppTypography('Google Sans Flex', ['Noto Sans SC']);
  static AppTypography get system =>
      PlatformUtils.isOHOS || defaultTargetPlatform == TargetPlatform.linux
      ? const AppTypography('sans-serif')
      : const AppTypography(null);

  static AppTypography harmony({required bool traditional}) => traditional
      ? const AppTypography('HarmonyOS Sans', [
          'HarmonyOS Sans TC',
          'HarmonyOS Sans SC',
          'Noto Sans SC',
        ])
      : const AppTypography('HarmonyOS Sans', [
          'HarmonyOS Sans SC',
          'HarmonyOS Sans TC',
          'Noto Sans SC',
        ]);

  static AppTypography mixed({required bool traditional}) => traditional
      ? const AppTypography('Google Sans Flex', [
          'HarmonyOS Sans TC',
          'HarmonyOS Sans SC',
          'Noto Sans SC',
        ])
      : const AppTypography('Google Sans Flex', [
          'HarmonyOS Sans SC',
          'HarmonyOS Sans TC',
          'Noto Sans SC',
        ]);

  static bool _registered = false;

  static void registerLicenses() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      for (final (family, asset) in [
        ('Google Sans Flex', 'assets/fonts/LICENSE-GoogleSansFlex.txt'),
        ('Noto Sans SC', 'assets/fonts/LICENSE-NotoSansSC.txt'),
        ('Google Sans Code', 'assets/fonts/LICENSE-GoogleSansCode.txt'),
        ('HarmonyOS Sans', 'assets/fonts/LICENSE-HarmonyOSSans.txt'),
      ]) {
        yield LicenseEntryWithLineBreaks([
          family,
        ], await rootBundle.loadString(asset));
      }
    });
  }
}
