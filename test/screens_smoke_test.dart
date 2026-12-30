import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/widgets/settings_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/screens/dns_settings_screen.dart';
import 'package:arcadiaplus/src/screens/wallpaper_screen.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

/// Pumps [child] with the providers it reads.
///
/// The providers fall back to their defaults when storage has not been
/// initialised, which is what happens here: nothing in these screens may need a
/// plugin to draw.
Future<void> pumpScreen(
  WidgetTester tester,
  Widget child, {
  double textScale = 1,
  DnsSettingsProvider? dnsProvider,
}) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => dnsProvider ?? DnsSettingsProvider(),
        ),
        ChangeNotifierProvider(create: (_) => GeneralSettingsProvider()),
        ChangeNotifierProvider(create: (_) => WallpaperProvider()),
      ],
      child: MaterialApp(
        theme: ThemeData(useMaterial3: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'fresh DNS settings allow preferred encryption and recursion together',
    (tester) async {
      final dns = DnsSettingsProvider(
        read: () async => DnsSettings(),
        write: (_) async {},
      );
      await pumpScreen(tester, const DnsSettingsScreen(), dnsProvider: dns);
      final switches = <String, bool>{
        'Prefer encrypted DNS': true,
        'Block plaintext DNS (strict)': false,
        'Recursive Resolver': true,
      };
      for (final entry in switches.entries) {
        final tile = find
            .widgetWithText(SwitchListTile, entry.key)
            .hitTestable();
        await tester.scrollUntilVisible(
          tile,
          190,
          scrollable: find.byType(Scrollable).first,
        );
        final control = tester.widget<SwitchListTile>(tile);
        expect(control.value, entry.value);
        expect(control.onChanged, isNotNull);
      }
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(SwitchListTile, 'Recursive Resolver').hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(dns.useRecursiveResolver, isFalse);
      expect(dns.preferEncryptedDns, isTrue);
      expect(dns.requireEncryptedDns, isFalse);
    },
  );

  testWidgets('DNS Material 3 picker fits a narrow screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final savedModes = <String>[];
    final dns = DnsSettingsProvider(
      read: () async => DnsSettings(dnsMode: 'fake-ip'),
      write: (settings) async => savedModes.add(settings.dnsMode),
    );
    await pumpScreen(
      tester,
      const DnsSettingsScreen(),
      textScale: 2,
      dnsProvider: dns,
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(SettingsPicker, 'DNS Mode').hitTestable(),
      200,
      maxScrolls: 50,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(tester.takeException(), isNull);
    final modePicker = find.widgetWithText(SettingsPicker, 'DNS Mode');
    expect(modePicker.hitTestable(), findsOneWidget);
    await tester.tap(modePicker);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(MenuItemButton, 'Fake-IP').hitTestable(),
      findsOneWidget,
    );
    final redirHost = find.widgetWithText(MenuItemButton, 'Redir-Host');
    expect(tester.getSize(redirHost).width, lessThan(280));
    await tester.tap(redirHost.hitTestable());
    await tester.pumpAndSettle();
    expect(dns.dnsMode, 'redir-host');
    await tester.ensureVisible(modePicker);
    await tester.pumpAndSettle();
    await tester.tap(modePicker);
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(MenuItemButton, 'Fake-IP').hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(dns.dnsMode, 'fake-ip');
    expect(savedModes, ['redir-host', 'fake-ip']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the DNS screen draws every section it owns', (tester) async {
    await pumpScreen(tester, const DnsSettingsScreen());

    // The three sections this screen is responsible for. The third one starts
    // below the fold on the test viewport, so it is scrolled to rather than
    // assumed to be built: a `ListView` builds what it shows.
    expect(find.text('Basic Settings'), findsOneWidget);
    expect(find.text('DNS Behaviour'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('DNS Servers'),
      300,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('DNS Servers'), findsOneWidget);

    const defaults = DnsSettings.defaultNameservers;
    expect(defaults.length, greaterThan(2));
    await tester.scrollUntilVisible(
      find.text('${defaults.length} servers'),
      150,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('${defaults.length} servers'), findsOneWidget);
    expect(find.text('0 servers'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('DNS bootstrap editor saves literal IPv6 DoQ endpoints', (
    tester,
  ) async {
    final dns = DnsSettingsProvider(
      read: () async => DnsSettings(overrideDns: true),
      write: (_) async {},
    );
    await pumpScreen(tester, const DnsSettingsScreen(), dnsProvider: dns);
    final tile = find.text('Bootstrap resolvers').hitTestable();
    await tester.scrollUntilVisible(
      tile,
      250,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.tap(tile);
    await tester.pumpAndSettle();

    final field = find.byType(TextField).hitTestable();
    final add = find.byIcon(Icons.add).hitTestable();
    await tester.enterText(field, 'quic://dns.alidns.com');
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(dns.bootstrap, isEmpty);

    const address = 'quic://[2400:3200::1]:853#dns.alidns.com';
    await tester.enterText(field, address);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(dns.bootstrap, [address]);
  });

  testWidgets('the wallpaper editor opens on animated petals with no image', (
    tester,
  ) async {
    await pumpScreen(tester, const WallpaperScreen());

    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Material 3 Expressive'), findsOneWidget);
    expect(
      tester.widget<Switch>(find.byKey(const ValueKey('animate-petals'))).value,
      isTrue,
    );
    for (final shape in PetalShape.values) {
      expect(find.byKey(ValueKey('petal-${shape.name}')), findsOneWidget);
    }
    expect(find.text('Choose image'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    expect(tester.takeException(), isNull);
  });
}
