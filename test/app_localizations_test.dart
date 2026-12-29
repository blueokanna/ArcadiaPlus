import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/locale_provider.dart';

void main() {
  test(
    'primary system locale prefers explicit scripts and defaults to English',
    () {
      Locale resolve(Locale? locale) => AppLocalizations.resolveLocale(
        locale,
        AppLocalizations.supportedLocales,
      );
      expect(resolve(null), const Locale('en'));
      expect(resolve(const Locale('nl', 'NL')), const Locale('en'));
      expect(resolve(const Locale('fr', 'CA')), const Locale('fr'));
      for (final region in ['HK', 'MO', 'TW']) {
        expect(resolve(Locale('zh', region)), const Locale('zh', 'TW'));
      }
      expect(resolve(const Locale('zh')), const Locale('zh', 'CN'));
      expect(resolve(const Locale('zh', 'SG')), const Locale('zh', 'CN'));
      expect(
        resolve(
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hans',
            countryCode: 'HK',
          ),
        ),
        const Locale('zh', 'CN'),
      );
      expect(
        resolve(
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
            countryCode: 'CN',
          ),
        ),
        const Locale('zh', 'TW'),
      );
    },
  );

  test(
    'locale selector and localization delegate support the same locales',
    () {
      final selectorLocales = LocaleProvider.supportedLocales
          .map((info) => info.locale)
          .whereType<Locale>()
          .toSet();

      expect(selectorLocales, AppLocalizations.supportedLocales.toSet());
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    test('${locale.toLanguageTag()} has every localization key', () {
      expect(
        AppLocalizations.missingTranslationKeys(locale),
        isEmpty,
        reason: '${locale.toLanguageTag()} contains untranslated keys',
      );
    });
  }
}
