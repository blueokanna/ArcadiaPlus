import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/widgets/region_flag.dart';
import 'package:country_flags/country_flags.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('node labels extract actual flag pairs and recognizable prefixes', () {
    expect(proxyRegionLabel('🇭🇰 香港S01'), (name: '香港S01', countryCode: 'HK'));
    expect(proxyRegionLabel('JP 日本S01 | IEPL').countryCode, 'JP');
    expect(proxyRegionLabel('UK · London').countryCode, 'GB');
    expect(proxyRegionLabel('Toronto CA01').countryCode, isNull);
    expect(proxyRegionLabel('🇯🇵'), (name: 'JP', countryCode: 'JP'));
  });

  testWidgets(
    'Windows flags are packaged assets with an unknown-code fallback',
    (tester) async {
      final bytes = await tester.runAsync(
        () => rootBundle.load('packages/country_flags/res/si/hk.si'),
      );
      expect(bytes!.lengthInBytes, greaterThan(0));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: const Row(
            children: [
              RegionFlag(
                countryCode: 'HK',
                fallback: Icon(Icons.public_rounded),
              ),
              RegionFlag(
                countryCode: 'XX',
                fallback: Icon(Icons.language_rounded),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(CountryFlag), findsNWidgets(2));
      expect(find.byIcon(Icons.language_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
