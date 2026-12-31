import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/services/wallpaper_image.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/widgets/expressive_shape.dart';

void main() {
  testWidgets(
    'petals morph in a visible inactive window and stop when hidden',
    (tester) async {
      final lifecycle = AppLifecycle.instance;
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);
      addTearDown(
        () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
      );
      AppMemoryPolicy.configure(PaintingBinding.instance.imageCache);
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => WallpaperProvider(),
          child: const MaterialApp(
            home: WallpaperBackdrop(child: SizedBox.expand()),
          ),
        ),
      );
      final petals = find.byKey(const ValueKey('wallpaper-petals'));
      final progress = tester.widget<ExpressiveShape>(petals).progress;
      final first = progress.value;
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 1));
      expect(progress.value, greaterThan(first));
      final pausedAt = progress.value;
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump();
      expect(petals, findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 12));
      expect(progress.value, pausedAt);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump();
      expect(petals, findsOneWidget);
      expect(tester.widget<ExpressiveShape>(petals).progress.value, pausedAt);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(progress.value, closeTo(pausedAt + 1 / 32, .0001));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'wallpaper rejects files beyond the encoded and dimension limits',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'wallpaper-limit-',
        );
        try {
          final oversized = File('${directory.path}/over.img');
          final handle = await oversized.open(mode: FileMode.write);
          try {
            await handle.truncate(WallpaperImage.maxEncodedBytes + 1);
          } finally {
            await handle.close();
          }
          await expectLater(
            WallpaperImage.readFrame(oversized.path, 32),
            throwsFormatException,
          );
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
          final picture = recorder.endRecording();
          final wide = await picture.toImage(
            WallpaperImage.maxSourceExtent + 1,
            1,
          );
          picture.dispose();
          final png = (await wide.toByteData(format: ui.ImageByteFormat.png))!;
          wide.dispose();
          final panoramic = await File('${directory.path}/panoramic.png')
              .writeAsBytes(
                png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
              );
          await expectLater(
            WallpaperImage.readFrame(panoramic.path, 32),
            throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'message',
                contains('dimensions'),
              ),
            ),
          );
        } finally {
          await directory.delete(recursive: true);
        }
      });
    },
  );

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
    AppMemoryPolicy.sample(cache, 100000000);
    expect(cache.currentSizeBytes, bytes);
    cache.maximumSizeBytes = bytes;
    AppMemoryPolicy.sample(cache, 100000000);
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
      AppMemoryPolicy.sample(cache, 240000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(cache.maximumSizeBytes, 1 << 20);
      AppMemoryPolicy.sample(cache, 230000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      AppMemoryPolicy.sample(cache, 205000000);
      expect(AppMemoryPolicy.constrained.value, isFalse);
      expect(cache.maximumSizeBytes, 3 << 20);
      AppMemoryPolicy.sample(cache, 110000000);
      expect(cache.maximumSizeBytes, 6 << 20);
      AppMemoryPolicy.sample(cache, null, pressure: true);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(cache.maximumSize, 8);
    },
  );

  test(
    'repeated system warnings extend visual relief independently of RSS trims',
    () {
      final cache = ImageCache();
      AppMemoryPolicy.configure(cache, platform: TargetPlatform.android);
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppMemoryPolicy.sample(cache, 375000000);
      expect(AppMemoryPolicy.constrained.value, isTrue);
      expect(AppMemoryPolicy.underPressure.value, isFalse);
      for (var i = 0; i < 2; i++) {
        AppMemoryPolicy.sample(cache, null, pressure: true);
        AppMemoryPolicy.sample(cache, 375000000);
        expect(AppMemoryPolicy.underPressure.value, isTrue);
      }
      AppMemoryPolicy.sample(cache, null);
      expect(AppMemoryPolicy.underPressure.value, isFalse);
      expect(cache.maximumSizeBytes, 1 << 20);
    },
  );

  testWidgets('wallpaper decoding uses three fixed cache keys', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(420, 920), devicePixelRatio: 3),
          child: Builder(
            builder: (context) {
              final first = WallpaperBackdrop.imageProvider(
                '/wallpaper.jpg',
                blur: 12,
              );
              final blurred = WallpaperBackdrop.imageProvider(
                '/wallpaper.jpg',
                blur: 40,
              );
              final sharp = WallpaperBackdrop.imageProvider('/wallpaper.jpg');
              final limited = WallpaperBackdrop.imageProvider(
                '/wallpaper.jpg',
                constrained: true,
              );
              expect(first.extent, 768);
              expect(blurred, first);
              expect(sharp.extent, 1536);
              expect(limited, first);
              expect(
                WallpaperBackdrop.imageProvider(
                  '/wallpaper.jpg',
                  blur: 8,
                  constrained: true,
                ).extent,
                512,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  });

  testWidgets(
    'the last wallpaper listener releases the decoded variant alone',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'arcadia-live-',
        );
        try {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
          final picture = recorder.endRecording();
          final image = await picture.toImage(64, 64);
          picture.dispose();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = await File('${directory.path}/image.png').writeAsBytes(
            png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
          Future<(ImageStream, ImageStreamListener)> mount(
            WallpaperImage key,
          ) async {
            final ready = Completer<void>();
            final stream = key.resolve(ImageConfiguration.empty);
            final listener = ImageStreamListener((info, _) {
              info.dispose();
              ready.complete();
            }, onError: ready.completeError);
            stream.addListener(listener);
            await ready.future;
            return (stream, listener);
          }

          final original = WallpaperImage(file.path, 64);
          final smaller = WallpaperImage(file.path, 32);
          final (backdrop, first) = await mount(original);
          final (preview, second) = await mount(original);
          expect(preview.completer, same(backdrop.completer));
          final (next, third) = await mount(smaller);
          backdrop.removeListener(first);
          expect(cache.statusForKey(original).live, isTrue);
          expect(cache.statusForKey(original).keepAlive, isTrue);
          preview.removeListener(second);
          expect(cache.statusForKey(original).untracked, isTrue);
          expect(cache.statusForKey(smaller).live, isTrue);
          next.removeListener(third);
          expect(cache.statusForKey(smaller).untracked, isTrue);
        } finally {
          await directory.delete(recursive: true);
        }
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'blurred wallpaper buffers stay within their decoded size limits',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'arcadia-blur-',
        );
        try {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(Colors.green, BlendMode.src);
          final picture = recorder.endRecording();
          final large = await picture.toImage(1536, 1536);
          picture.dispose();
          final png = await large.toByteData(format: ui.ImageByteFormat.png);
          large.dispose();
          final file = await File('${directory.path}/背景.png').writeAsBytes(
            png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
          for (final (constrained, expectedBytes) in [
            (false, 2359296),
            (true, 1048576),
          ]) {
            final provider = WallpaperBackdrop.imageProvider(
              file.path,
              blur: 18,
              constrained: constrained,
            );
            final frame = await WallpaperImage.readFrame(
              file.path,
              provider.extent,
            );
            try {
              expect(frame.width * frame.height * 4, expectedBytes);
            } finally {
              frame.dispose();
            }
          }
        } finally {
          await directory.delete(recursive: true);
        }
      });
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
    'hidden trims release the cache without delaying glass on resume',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      AppMemoryPolicy.start();
      try {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        binding.handleMemoryPressure();
        expect(PaintingBinding.instance.imageCache.currentSizeBytes, 0);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(AppMemoryPolicy.underPressure.value, isFalse);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleMemoryPressure();
        expect(AppMemoryPolicy.underPressure.value, isTrue);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        binding.handleMemoryPressure();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(AppMemoryPolicy.underPressure.value, isTrue);
        await tester.pump(const Duration(seconds: 5));
        expect(AppMemoryPolicy.underPressure.value, isFalse);
      } finally {
        AppMemoryPolicy.stop();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        AppMemoryPolicy.configure(PaintingBinding.instance.imageCache);
      }
    },
  );

  testWidgets('system memory pressure clears retained images automatically', (
    tester,
  ) async {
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
      () =>
          OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image!))),
    );
    await tester.pump();
    expect(cache.currentSizeBytes, greaterThan(0));
    tester.binding.handleMemoryPressure();
    expect(cache.currentSizeBytes, 0);
    AppMemoryPolicy.stop();
  });

  testWidgets('RSS and the core heap share a three second foreground timer', (
    tester,
  ) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var reads = 0;
    AppMemoryPolicy.start(readCore: () => ++reads);
    try {
      final first = AppMemoryPolicy.memory.value;
      expect(first.residentBytes, greaterThan(0));
      expect(first.coreBytes, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(AppMemoryPolicy.memory.value, same(first));
      await tester.pump(const Duration(seconds: 1));
      final second = AppMemoryPolicy.memory.value;
      expect(second.coreBytes, 2);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 30));
      expect(AppMemoryPolicy.memory.value, same(second));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(AppMemoryPolicy.memory.value.coreBytes, 3);
      expect(AppMemoryPolicy.memory.value.residentBytes, greaterThan(0));
    } finally {
      AppMemoryPolicy.stop();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      AppMemoryPolicy.configure(PaintingBinding.instance.imageCache);
    }
  });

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
              provider = WallpaperBackdrop.imageProvider(file.path);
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
          expect(info.image.height, WallpaperImage.sharpExtent);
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
