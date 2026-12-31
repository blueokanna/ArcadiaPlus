import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/screens/wallpaper_screen.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/expressive_shape.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_new_shapes/material_new_shapes.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _WallpaperStore extends InMemorySharedPreferencesStore {
  _WallpaperStore() : super.withData({});
  bool reject = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (reject && key == 'flutter.wallpaperSettings') {
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = StorageService.instance;
  late SharedPreferences preferences;
  late _WallpaperStore backend;
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('arcadia-background-');
    addTearDown(() => directory.delete(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = backend = _WallpaperStore();
    preferences = await SharedPreferences.getInstance();
    await storage.init();
    AppMemoryPolicy.constrained.value = false;
  });

  test('rejected consecutive edits and slider previews restore the committed image', () async {
    final file = await File('${directory.path}/wallpapers/retained.png')
        .create(recursive: true);
    final original = WallpaperSettings(imagePath: file.path, zoom: 1.75);
    await storage.saveWallpaperSettings(original);
    final provider = WallpaperProvider();
    addTearDown(provider.dispose);
    await provider.ready;
    backend.reject = true;
    await Future.wait([
      expectLater(
        provider.setBackground(mode: BackgroundMode.plain),
        throwsStateError,
      ),
      expectLater(
        provider.setBackground(shape: PetalShape.clover8),
        throwsStateError,
      ),
    ]);
    expect(provider.settings.toJson(), original.toJson());
    provider.setZoom(2.5);
    expect(provider.zoom, 2.5);
    final failed = Completer<void>();
    void listener() {
      if (provider.saveFailed) failed.complete();
    }

    provider.addListener(listener);
    provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await failed.future;
    provider.removeListener(listener);
    expect(provider.zoom, 1.75);
    expect((await storage.getWallpaperSettings()).toJson(), original.toJson());
    await provider.clearImage();
    expect(provider.lastError, isA<StateError>());
    expect(await file.exists(), isTrue);
    backend.reject = false;
    await provider.setBackground(mode: BackgroundMode.expressive);
    expect(provider.saveFailed, isFalse);
    expect(
      (await storage.getWallpaperSettings()).mode,
      BackgroundMode.expressive,
    );
  });

  test('switching modes preserves the stored file and framing until explicit removal', () async {
    final file = await File('${directory.path}/wallpapers/test.png')
        .create(recursive: true);
    await storage.saveWallpaperSettings(
      WallpaperSettings(imagePath: file.path, zoom: 1.5),
    );
    final provider = WallpaperProvider();
    addTearDown(provider.dispose);
    await provider.setBackground(mode: BackgroundMode.plain);
    expect(provider.settings.mode, BackgroundMode.plain);
    expect(provider.isVisible, isFalse);
    await provider.setBackground(
      mode: BackgroundMode.expressive,
      animateShapes: false,
      shape: PetalShape.clover8,
    );
    expect(await file.exists(), isTrue);
    await provider.setBackground(mode: BackgroundMode.image);
    expect(provider.isVisible, isTrue);
    expect(provider.zoom, 1.5);
    await provider.clearImage();
    final result = await storage.getWallpaperSettings();
    expect(result.mode, BackgroundMode.expressive);
    expect(result.animateShapes, isFalse);
    expect(result.shape, PetalShape.clover8);
    expect(result.imagePath, isNull);
    expect(await file.exists(), isFalse);
  });

  testWidgets(
    'the static shape, preview and plain background persist across restart',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 900);
      addTearDown(tester.view.reset);
      final provider = WallpaperProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: WallpaperBackdrop(child: child!),
            ),
            home: const WallpaperScreen(),
          ),
        ),
      );
      await tester.pump();
      final petals = find.byKey(const ValueKey('wallpaper-petals'));
      final active = tester.widget<ExpressiveShape>(petals).progress;
      final shapes = tester.widgetList<ExpressiveShape>(
        find.descendant(
          of: find.byType(PetalBackdrop),
          matching: find.byType(ExpressiveShape),
        ),
      );
      expect(shapes.length, 4);
      expect(
        shapes.every((shape) => identical(active, shape.progress)),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(active.value, greaterThan(0));
      final lifecycle = AppLifecycle.instance;
      addTearDown(
        () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
      );
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump();
      expect(find.byType(PetalBackdrop), findsNothing);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(PetalBackdrop), findsNWidgets(2));
      final firstChoice = find.byKey(const ValueKey('petal-clover8'));
      await tester.ensureVisible(firstChoice);
      await tester.pump();
      await tester.tap(firstChoice);
      await tester.pump();
      await tester.pump();
      expect(active.value, 0);
      expect(tester.widget<ExpressiveShape>(petals).petal, PetalShape.clover8);
      await tester.tap(find.byKey(const ValueKey('animate-petals')));
      await tester.pumpAndSettle();
      final clover = find.byKey(const ValueKey('petal-clover4'));
      await tester.ensureVisible(clover);
      await tester.pumpAndSettle();
      await tester.tap(clover);
      await tester.pumpAndSettle();
      final shape = tester.widget<ExpressiveShape>(petals);
      expect(shape.progress.value, 0);
      expect(shape.petal, PetalShape.clover4);
      expect(tester.binding.transientCallbackCount, 0);
      final mode = find.byKey(const ValueKey('background-mode'));
      await tester.ensureVisible(mode);
      await tester.pumpAndSettle();
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'None'));
      await tester.pumpAndSettle();
      expect(find.byType(PetalBackdrop), findsNothing);
      // The storage queue is initialized alongside the real file system in
      // setUp. Let its first continuation run outside the simulated frame clock.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      final saved = WallpaperSettings.fromJson(
        jsonDecode(preferences.getString('wallpaperSettings')!),
      );
      expect(saved.mode, BackgroundMode.plain);
      expect(saved.shape, PetalShape.clover4);
      expect(saved.animateShapes, isFalse);
      final restored = WallpaperProvider();
      addTearDown(restored.dispose);
      await tester.pump();
      expect(restored.settings.toJson(), saved.toJson());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cached petals match the reference morph in both directions', (
    tester,
  ) async {
    const size = Size(371, 293);
    final polygons = [
      MaterialShapes.flower,
      MaterialShapes.clover8Leaf,
      MaterialShapes.cookie12Sided,
      MaterialShapes.clover4Leaf,
    ];
    final progress = AnimationController(vsync: tester);
    addTearDown(progress.dispose);
    for (final reverse in [false, true]) {
      await tester.pumpWidget(
        ExpressiveShape.petals(
          shape: PetalShape.flower,
          progress: progress,
          reverse: reverse,
          child: const SizedBox.expand(),
        ),
      );
      final clip = tester.widget<ClipPath>(find.byType(ClipPath)).clipper!;
      for (var i = 0; i < polygons.length; i++) {
        final morph = Morph(polygons[i], polygons[(i + 1) % polygons.length]);
        for (final t in [0.0, .125, .5, .8, .999]) {
          progress.value = (i + t) / polygons.length;
          final diameter = size.shortestSide * .9;
          final transform = Matrix4.identity()
            ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
            ..rotateZ(2 * math.pi * progress.value * (reverse ? -1 : 1))
            ..scaleByDouble(diameter, diameter, 1, 1)
            ..translateByDouble(-.5, -.5, 0, 1);
          final reference = morph
              .toPath(progress: Curves.easeInOutSine.transform(t))
              .transform(transform.storage)
              .computeMetrics()
              .single;
          final actual = clip.getClip(size).computeMetrics().single;
          expect(actual.isClosed, isTrue);
          expect(actual.length, closeTo(reference.length, .05));
          for (var j = 0; j < 32; j++) {
            final point = actual
                .getTangentForOffset(j * actual.length / 32)!
                .position;
            final expected = reference
                .getTangentForOffset(j * reference.length / 32)!
                .position;
            expect((point - expected).distance, lessThan(.05));
          }
        }
      }
    }
  });

  testWidgets(
    'the petal cycle closes and accessibility and memory pressure stop its clock',
    (tester) async {
      final provider = WallpaperProvider();
      addTearDown(provider.dispose);
      final petals = find.byKey(const ValueKey('wallpaper-petals'));
      Future<void> mount({bool reduce = false, bool contrast = false}) async {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  disableAnimations: reduce,
                  highContrast: contrast,
                ),
                child: const WallpaperBackdrop(child: SizedBox.expand()),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await mount();
      final clip = tester
          .widget<ClipPath>(
            find.descendant(of: petals, matching: find.byType(ClipPath)),
          )
          .clipper!;
      Rect bounds() => clip.getClip(const Size.square(240)).getBounds();
      final initial = bounds();
      await tester.pump(const Duration(seconds: 3));
      expect(bounds(), isNot(initial));
      for (var i = 0; i < 29; i++) {
        await tester.pump(const Duration(seconds: 1));
        final rect = bounds();
        expect(rect.isFinite, isTrue);
        expect(rect.shortestSide, greaterThan(160));
        expect(rect.longestSide, lessThanOrEqualTo(241));
      }
      expect(bounds().width, closeTo(initial.width, .01));
      await mount(reduce: true);
      expect(tester.binding.transientCallbackCount, 0);
      await mount(contrast: true);
      expect(tester.binding.transientCallbackCount, 0);
      await mount();
      final cache = ImageCache();
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppMemoryPolicy.sample(cache, 370000000);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(AppMemoryPolicy.underPressure.value, isFalse);
      AppMemoryPolicy.sample(cache, null, pressure: true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      AppMemoryPolicy.sample(cache, 370000000);
      AppMemoryPolicy.sample(cache, 370000000);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      AppMemoryPolicy.sample(cache, 100000000);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
