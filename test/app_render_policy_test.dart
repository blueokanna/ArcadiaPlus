import 'package:arcadiaplus/src/utils/app_render_policy.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
