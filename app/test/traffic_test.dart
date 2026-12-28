import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/traffic.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Clock, Traffic;

class _FakeClock implements Clock {
  int ms = 0;
  @override
  int nowMs() => ms;
  @override
  Future<void> delay(int d) async {}
  void advance(Duration d) => ms += d.inMilliseconds;
}

void main() {
  group('TrafficMeter idle flat-buffer stability and running-sum graphLine', () {
    test('idle meter keeps identical flat-zero buffers and sends zero notifications', () {
      final clock = _FakeClock();
      final t = Traffic(clock);
      final meter = TrafficMeter(t, points: 10);
      var heard = 0;
      meter.addListener(() => heard++);

      final initialIn = meter.inLine;
      final initialOut = meter.outLine;
      expect(initialIn, List<double>.filled(10, 0.0));
      expect(initialOut, List<double>.filled(10, 0.0));

      for (var s = 0; s < 25; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
        expect(identical(meter.inLine, initialIn), isTrue);
        expect(identical(meter.outLine, initialOut), isTrue);
      }
      expect(heard, 0);
      expect(meter.inRates.length, 10);
      expect(meter.outRates.length, 10);
      expect(meter.inText, '0 B/s');
      expect(meter.outText, '0 B/s');
    });

    test('traffic spike fades cleanly back to exact flat-zero idle state', () {
      final clock = _FakeClock();
      final t = Traffic(clock);
      final meter = TrafficMeter(t, points: 8);
      var heard = 0;
      meter.addListener(() => heard++);

      t
        ..received(3333)
        ..sent(777);
      clock.advance(const Duration(seconds: 1));
      meter.sample();
      expect(heard, 1);
      expect(meter.inLine.last, greaterThan(0));
      expect(meter.outLine.last, greaterThan(0));

      // Advance past both the 8-point buffer and the 5-sample smoothing window.
      for (var s = 0; s < 16; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
      }
      expect(meter.inLine, List<double>.filled(8, 0.0));
      expect(meter.outLine, List<double>.filled(8, 0.0));
      expect(meter.inText, '0 B/s');
      expect(meter.outText, '0 B/s');

      final settledIn = meter.inLine;
      final settledOut = meter.outLine;
      final heardAtSettle = heard;
      for (var s = 0; s < 10; s++) {
        clock.advance(const Duration(seconds: 1));
        meter.sample();
        expect(identical(meter.inLine, settledIn), isTrue);
        expect(identical(meter.outLine, settledOut), isTrue);
      }
      expect(heard, heardAtSettle);
    });

    test('graphLine running sum matches moving average and clears fractional drift to exact 0.0', () {
      expect(graphLine(const <double>[], 0), isEmpty);
      expect(graphLine(const <double>[0, 10, 0, 10, 0], 5, window: 2), <double>[0, 5, 5, 5, 5]);
      // Left-padded when fewer samples than points.
      expect(graphLine(const <double>[10, 20], 4, window: 2), <double>[0, 0, 5, 15]);
      // Fractional samples followed by zeros recover exact 0.0 without IEEE-754 residual.
      final line = graphLine(const <double>[0.1, 0.2, 0.3, 0, 0, 0, 0, 0], 8, window: 3);
      expect(line[5], 0.0);
      expect(line[6], 0.0);
      expect(line[7], 0.0);
    });
  });
}
