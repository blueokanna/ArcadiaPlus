import 'dart:ui' show FrameTiming;

import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/app_memory_policy.dart';
import 'package:arcadiaplus/src/utils/app_render_policy.dart';
import 'package:arcadiaplus/src/widgets/exit_globe.dart';
import 'package:arcadiaplus/src/widgets/expressive_shape.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  test(
    'frame load follows refresh rate and changes quality with hysteresis',
    () {
      final meter = FrameLoadMeter();
      var time = 0;
      void window({required double hz, required int raster, int count = 32}) {
        for (var i = 0; i < count; i++) {
          time += (1000000 / hz).round();
          meter.add(build: 1000, raster: raster, time: time, refreshRate: hz);
        }
      }

      window(hz: 60, raster: 10000, count: 128);
      expect(meter.limited, isFalse);
      window(hz: 120, raster: 10000);
      expect(meter.limited, isFalse);
      window(hz: 120, raster: 10000);
      expect(meter.limited, isTrue);
      window(hz: 120, raster: 3000, count: 96);
      expect(meter.limited, isTrue);
      time += 4000000;
      window(hz: 120, raster: 3000);
      expect(meter.limited, isFalse);
      window(hz: 120, raster: 10000);
      meter.clearWindow();
      window(hz: 120, raster: 10000);
      expect(meter.limited, isFalse);
    },
  );

  testWidgets(
    'slow frames keep the petals and exit marker moving at a lower rate',
    (tester) async {
      final cache = ImageCache();
      AppMemoryPolicy.configure(cache);
      addTearDown(() => AppMemoryPolicy.configure(cache));
      AppRenderPolicy.start();
      addTearDown(AppRenderPolicy.stop);
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => WallpaperProvider(),
          child: const MaterialApp(
            home: WallpaperBackdrop(
              child: Center(
                child: SizedBox.square(
                  dimension: 140,
                  child: ExitGlobe(coordinates: (latitude: 20, longitude: 30)),
                ),
              ),
            ),
          ),
        ),
      );
      final motion = tester
          .widget<ExpressiveShape>(
            find.byKey(const ValueKey('wallpaper-petals')),
          )
          .progress;
      final paint = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byType(ExitGlobe),
              matching: find.byType(CustomPaint),
            ),
          )
          .last
          .painter!;
      var pulses = 0;
      void onPulse() => pulses++;
      paint.addListener(onPulse);

      void report(int count, int raster, int start) {
        tester.binding.platformDispatcher.onReportTimings!(
          List.generate(count, (i) {
            final time = start + i * 50000;
            return FrameTiming(
              vsyncStart: time,
              buildStart: time,
              buildFinish: time + 1000,
              rasterStart: time + 1000,
              rasterFinish: time + 1000 + raster,
              rasterFinishWallTime: time + 1000 + raster,
            );
          }),
        );
      }

      report(64, 45000, 0);
      expect(AppRenderPolicy.limited.value, isTrue);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      final initial = motion.value;
      await tester.pump(const Duration(milliseconds: 800));
      expect(motion.value, closeTo(initial + .8 / 32, .0001));
      expect(pulses, inInclusiveRange(1, 10));

      final paused = motion.value;
      final before = pulses;
      AppMemoryPolicy.sample(cache, null, pressure: true);
      await tester.pump(const Duration(seconds: 2));
      expect(motion.value, paused);
      expect(pulses, before);
      AppMemoryPolicy.sample(cache, 160000000);
      AppMemoryPolicy.sample(cache, 160000000);
      await tester.pump(const Duration(milliseconds: 800));
      expect(motion.value, closeTo(paused + .8 / 32, .0001));
      expect(pulses, greaterThan(before));

      report(96, 1000, 4000000);
      expect(AppRenderPolicy.limited.value, isFalse);
      await tester.pump();
      final resumed = motion.value;
      final previous = pulses;
      await tester.pump(const Duration(milliseconds: 100));
      expect(motion.value, closeTo(resumed + .1 / 32, .0001));
      expect(pulses, previous + 2);
      final lifecycle = AppLifecycle.instance;
      addTearDown(
        () => lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed),
      );
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 1));
      expect(pulses, previous + 2);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 100));
      expect(pulses, previous + 4);
      report(64, 45000, 10000000);
      expect(AppRenderPolicy.limited.value, isTrue);
      paint.removeListener(onPulse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );
}
