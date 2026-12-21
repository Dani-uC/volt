import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/scope_trace.dart';
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';

TraceBuffer _squareWave({
  double toggleEvery = 0.01, // seconds per half period
  double dt = 1e-4,
  int count = 1000,
  double high = 5.0,
}) {
  final buffer = TraceBuffer(capacity: count + 10);
  for (var i = 0; i < count; i++) {
    final t = i * dt;
    final isHigh = (t / toggleEvery).floor() % 2 == 0;
    buffer.add(t, isHigh ? high : 0.0);
  }
  return buffer;
}

void main() {
  group('TraceBuffer', () {
    test('thins old samples instead of dropping the timeline', () {
      final buffer = TraceBuffer(capacity: 100);
      for (var i = 0; i < 1000; i++) {
        buffer.add(i.toDouble(), i.toDouble());
      }
      expect(buffer.length, lessThanOrEqualTo(100));
      expect(buffer.length, greaterThanOrEqualTo(40));
      // The very first sample is still there: no hole at the left edge.
      expect(buffer.firstTime, 0.0);
      expect(buffer.lastTime, 999.0);
      // Newest data is always retained at full resolution.
      expect(buffer.valueAt(buffer.length - 1), 999.0);
      // Times stay sorted.
      for (var i = 1; i < buffer.length; i++) {
        expect(buffer.timeAt(i), greaterThanOrEqualTo(buffer.timeAt(i - 1)));
      }
    });

    test('thinning keeps peaks of old data', () {
      final buffer = TraceBuffer(capacity: 100);
      for (var i = 0; i < 40; i++) {
        buffer.add(i.toDouble(), i == 10 ? 50.0 : 0.0);
      }
      for (var i = 40; i < 2000; i++) {
        buffer.add(i.toDouble(), 0.0);
      }
      var peak = 0.0;
      for (var i = 0; i < buffer.length; i++) {
        if (buffer.valueAt(i) > peak) peak = buffer.valueAt(i);
      }
      expect(peak, 50.0);
    });

    test('a damped LC wave keeps its envelope at every age', () {
      // Regression: the old 4-to-2 thinning was applied again and again to
      // the oldest samples, so the largest (oldest) part of a decaying wave
      // ended up as far-apart points joined by straight lines.
      const f = 1.0; // Hz, so one cycle is one second
      const tau = 800.0; // decay time constant, seconds
      const perCycle = 16;
      const cycles = 3000;
      final buffer = TraceBuffer(capacity: 2000);
      for (var n = 0; n < cycles * perCycle; n++) {
        final t = n / (f * perCycle);
        buffer.add(t, 5 * math.exp(-t / tau) * math.cos(2 * math.pi * f * t));
      }
      expect(buffer.length, lessThanOrEqualTo(2000));
      expect(buffer.firstTime, 0.0);
      expect(buffer.summaryBucketWidth, greaterThan(0.0));

      for (final t0 in <double>[0, 60, 300, 900, 1800, 2700]) {
        final t1 = t0 + 100; // wider than a summary bucket
        var hi = -double.infinity;
        var lo = double.infinity;
        for (var i = buffer.lowerBound(t0); i < buffer.length; i++) {
          if (buffer.timeAt(i) >= t1) break;
          hi = math.max(hi, buffer.valueAt(i));
          lo = math.min(lo, buffer.valueAt(i));
        }
        final envStart = 5 * math.exp(-t0 / tau);
        final envEnd = 5 * math.exp(-t1 / tau);
        expect(hi, greaterThan(0.95 * envEnd), reason: 'max near t=$t0');
        expect(hi, lessThanOrEqualTo(envStart * 1.001), reason: 'max near t=$t0');
        expect(lo, lessThan(-0.95 * envEnd), reason: 'min near t=$t0');
      }

      // No hole bigger than a couple of summary buckets in the old region.
      final end = buffer.summaryEndTime!;
      final limit = 4 * buffer.summaryBucketWidth;
      for (var i = 1; i < buffer.length; i++) {
        if (buffer.timeAt(i) > end) break;
        expect(buffer.timeAt(i) - buffer.timeAt(i - 1), lessThanOrEqualTo(limit));
      }
    });

    test('clear() resets the summary state', () {
      final buffer = TraceBuffer(capacity: 64);
      for (var i = 0; i < 1000; i++) {
        buffer.add(i.toDouble(), (i % 7).toDouble());
      }
      expect(buffer.summaryBucketWidth, greaterThan(0.0));
      buffer.clear();
      expect(buffer.isEmpty, isTrue);
      expect(buffer.summaryBucketWidth, 0.0);
      buffer.add(5.0, 1.0);
      buffer.add(6.0, 2.0);
      expect(buffer.length, 2);
      expect(buffer.firstTime, 5.0);
    });

    test('ignores non-finite and out-of-order samples', () {
      final buffer = TraceBuffer();
      buffer.add(1.0, 1.0);
      buffer.add(double.nan, 2.0);
      buffer.add(2.0, double.infinity);
      buffer.add(0.5, 3.0);
      expect(buffer.length, 1);
    });

    test('lowerBound and valueAtTime interpolate correctly', () {
      final buffer = TraceBuffer();
      buffer.add(0.0, 0.0);
      buffer.add(1.0, 10.0);
      buffer.add(2.0, 0.0);
      expect(buffer.lowerBound(-1), 0);
      expect(buffer.lowerBound(1.0), 1);
      expect(buffer.lowerBound(1.5), 2);
      expect(buffer.lowerBound(3.0), 3);
      expect(buffer.valueAtTime(0.5), closeTo(5.0, 1e-12));
      expect(buffer.valueAtTime(1.5), closeTo(5.0, 1e-12));
      expect(buffer.valueAtTime(-0.1), isNull);
      expect(buffer.valueAtTime(2.1), isNull);
    });
  });

  group('computeTraceStats', () {
    test('measures a 50 Hz square wave', () {
      final buffer = _squareWave();
      final stats = computeTraceStats(buffer, 0.0, 0.1)!;
      expect(stats.max, 5.0);
      expect(stats.min, 0.0);
      expect(stats.peakToPeak, 5.0);
      expect(stats.mean, closeTo(2.5, 0.1));
      expect(stats.frequency, closeTo(50.0, 1.0));
      expect(stats.period, closeTo(0.02, 5e-4));
      expect(stats.duty, closeTo(0.5, 0.03));
    });

    test('a flat DC trace has no frequency', () {
      final buffer = TraceBuffer();
      for (var i = 0; i < 100; i++) {
        buffer.add(i * 1e-3, 3.3);
      }
      final stats = computeTraceStats(buffer, 0.0, 0.1)!;
      expect(stats.min, 3.3);
      expect(stats.max, 3.3);
      expect(stats.mean, closeTo(3.3, 1e-9));
      expect(stats.rms, closeTo(3.3, 1e-9));
      expect(stats.frequency, isNull);
    });

    test('needs at least two samples inside the window', () {
      final buffer = TraceBuffer();
      buffer.add(0.0, 1.0);
      expect(computeTraceStats(buffer, 0.0, 1.0), isNull);
    });
  });

  group('number helpers', () {
    test('niceCeil125 rounds up on the 1-2-5 ladder', () {
      expect(niceCeil125(0.9), closeTo(1.0, 1e-12));
      expect(niceCeil125(1.1), closeTo(2.0, 1e-12));
      expect(niceCeil125(2.1), closeTo(5.0, 1e-12));
      expect(niceCeil125(5.1), closeTo(10.0, 1e-12));
      expect(niceCeil125(0.0032), closeTo(0.005, 1e-15));
      expect(niceCeil125(-1), 1.0);
    });

    test('formatEngineering uses SI prefixes', () {
      expect(formatEngineering(0.0032, 'V'), '3.20 mV');
      expect(formatEngineering(4.7e-6, 'A'), '4.70 µA');
      expect(formatEngineering(1500, 'Hz'), '1.50 kHz');
      expect(formatEngineering(0, 'V'), '0 V');
    });
  });

  group('SimController timing', () {
    test('auto time step grows with speed on the 1-2-5 ladder', () {
      expect(SimController.autoTimeStepFor(0.001), 1e-6);
      expect(SimController.autoTimeStepFor(1.0), 5e-5);
      expect(SimController.autoTimeStepFor(10.0), 5e-4);
      expect(SimController.autoTimeStepFor(100.0), 1e-3);
    });

    test('a fast source gets at least 40 steps per period', () {
      expect(SimController.stepForFrequency(50), 5e-4);
      expect(SimController.stepForFrequency(1000), 2e-5);
      expect(SimController.stepForFrequency(10000), 2e-6);
      expect(SimController.stepForFrequency(1e6), 1e-6); // floor
    });
  });
}
