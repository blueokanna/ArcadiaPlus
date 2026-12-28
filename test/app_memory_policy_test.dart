import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a full cache keeps the warm entry until a pressure cleanup', (
    tester,
  ) async {
    final cache = ImageCache();
    final image = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      picture.dispose();
      return image;
    });
    final completer = OneFrameImageStreamCompleter(
      Future.value(ImageInfo(image: image!)),
    );
    cache.putIfAbsent('retained', () => completer);
    final listener = ImageStreamListener((info, _) => info.dispose());
    completer.addListener(listener);
    await tester.pump();
    final bytes = cache.currentSizeBytes;
    expect(bytes, greaterThan(0));
    AppMemoryPolicy.maintain(cache);
    expect(cache.currentSizeBytes, bytes);
    cache.maximumSizeBytes = bytes;
    AppMemoryPolicy.maintain(cache);
    expect(cache.currentSizeBytes, bytes);
    expect(AppMemoryPolicy.releaseImageCache(cache), bytes);
    expect(cache.currentSizeBytes, 0);
    expect(cache.liveImageCount, 1);
    completer.removeListener(listener);
    cache.clearLiveImages();
  });
  test('image cache retention has a mobile budget', () {
    final cache = ImageCache();
    AppMemoryPolicy.configure(cache, platform: TargetPlatform.android);
    expect(cache.maximumSizeBytes, 6 * 1024 * 1024);
    expect(cache.maximumSize, 32);
    expect(AppMemoryPolicy.processBudgetBytes, 300000000);
  });

  test(
    'RSS limits shrink and recover with hysteresis even on an empty cache',
    () {
      final cache = ImageCache();
      AppMemoryPolicy.configure(cache, platform: TargetPlatform.android);
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppMemoryPolicy.sample(cache, AppMemoryPolicy.softBudgetBytes);
      expect(cache.maximumSizeBytes, 3 << 20);
      AppMemoryPolicy.sample(cache, AppMemoryPolicy.softBudgetBytes - 1);
      expect(cache.maximumSizeBytes, 3 << 20);
      AppMemoryPolicy.sample(cache, 270000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(cache.maximumSizeBytes, 1 << 20);
      AppMemoryPolicy.sample(cache, 250000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      AppMemoryPolicy.sample(cache, 230000000);
      expect(AppMemoryPolicy.constrained.value, isFalse);
      expect(cache.maximumSizeBytes, 3 << 20);
      AppMemoryPolicy.sample(cache, 110000000);
      expect(cache.maximumSizeBytes, 6 << 20);
      AppMemoryPolicy.sample(cache, null, pressure: true);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(cache.maximumSize, 8);
    },
  );

  testWidgets(
    'a blurred wallpaper shares a smaller decode across zoom changes',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(420, 920),
              devicePixelRatio: 3,
            ),
            child: Builder(
              builder: (context) {
                final first = WallpaperBackdrop.imageProvider(
                  context,
                  '/wallpaper.jpg',
                  blur: 12,
                ) as ResizeImage;
                final zoomed = WallpaperBackdrop.imageProvider(
                  context,
                  '/wallpaper.jpg',
                  blur: 12,
                  zoom: 2.4,
                ) as ResizeImage;
                final sharp = WallpaperBackdrop.imageProvider(
                  context,
                  '/wallpaper.jpg',
                  zoom: 2.4,
                ) as ResizeImage;
                expect(
                  first.width! * first.height! * 4,
                  lessThanOrEqualTo(4 << 20),
                );
                expect(zoomed.width, first.width);
                expect(zoomed.height, first.height);
                expect(sharp.width, 2048);
                final limited = WallpaperBackdrop.imageProvider(
                  context,
                  '/background.jpg',
                  zoom: 2.5,
                  constrained: true,
                ) as ResizeImage;
                expect(
                  limited.width! * limited.height! * 4,
                  lessThanOrEqualTo(4 << 20),
                );
                expect(
                  first.width! * first.height! * 4,
                  lessThan(sharp.width! * sharp.height! * 4),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
    },
  );

  testWidgets('backgrounding pauses the image cache monitor until resume', (
    tester,
  ) async {
    final binding = tester.binding;
    final timers = <Timer>[];
    final zone = ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, duration, callback) {
        final timer = parent.createPeriodicTimer(zone, duration, callback);
        timers.add(timer);
        return timer;
      },
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    try {
      runZoned(() {
        AppMemoryPolicy.start();
        expect(timers.single.isActive, isTrue);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        expect(timers.single.isActive, isFalse);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(timers.where((timer) => timer.isActive), hasLength(1));
      }, zoneSpecification: zone);
    } finally {
      AppMemoryPolicy.stop();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    expect(timers.any((timer) => timer.isActive), isFalse);
  });

  testWidgets(
    'system memory pressure clears retained image accounting automatically',
    (tester) async {
      addTearDown(AppMemoryPolicy.stop);
      AppMemoryPolicy.start();
      final cache = PaintingBinding.instance.imageCache;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await tester.runAsync(() => picture.toImage(16, 16));
      picture.dispose();
      cache.putIfAbsent(
        'pressure-image',
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: image!)),
        ),
      );
      await tester.pump();
      AppMemoryPolicy.maintain(cache);
      expect(AppMemoryPolicy.retainedBytes.value, greaterThan(0));
      tester.binding.handleMemoryPressure();
      expect(cache.currentSizeBytes, 0);
      expect(AppMemoryPolicy.retainedBytes.value, 0);
      AppMemoryPolicy.stop();
    },
  );

  testWidgets(
    'a tall wallpaper decodes inside both bounds without stretching',
    (tester) async {
      late ImageProvider provider;
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('wallpaper-memory-'),
      ))!;
      final file = File('${directory.path}/tall.png');
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
        final picture = recorder.endRecording();
        final original = await picture.toImage(20, 5000);
        final bytes = (await original.toByteData(
          format: ui.ImageByteFormat.png,
        ))!;
        await file.writeAsBytes(bytes.buffer.asUint8List());
        original.dispose();
        picture.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              provider = WallpaperBackdrop.imageProvider(
                context,
                file.path,
                zoom: 4,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.runAsync(() async {
        final done = Completer<ImageInfo>();
        final stream = provider.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener(
          (info, _) => done.complete(info),
          onError: (Object error, StackTrace? stack) =>
              done.completeError(error, stack),
        );
        stream.addListener(listener);
        try {
          final info = await done.future.timeout(const Duration(seconds: 10));
          expect(info.image.height, lessThanOrEqualTo(2048));
          expect(info.image.width, lessThan(20));
          expect(info.image.height / info.image.width, closeTo(250, 30));
          info.dispose();
        } finally {
          stream.removeListener(listener);
          await provider.evict();
          await directory.delete(recursive: true);
        }
      });
    },
  );
}
