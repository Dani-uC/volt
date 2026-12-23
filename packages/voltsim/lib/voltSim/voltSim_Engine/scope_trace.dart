// scope_trace.dart
//
// Pure-Dart (no Flutter) data model + maths for the oscilloscope:
//   * TraceBuffer   - bounded (time, value) history for one channel
//   * ScopeQuantity - what a channel measures (V across, V at a pin, I ...)
//   * ScopeTrace    - one scope channel bound to a component or a wire
//   * computeTraceStats - min / max / Vpp / mean / RMS / frequency / duty
//   * niceStep / format helpers shared by the scope painter
//
// Keeping this free of Flutter imports lets it be unit-tested directly.

import 'dart:math' as math;

/// Maximum number of simultaneously displayed scope channels.
const int kMaxScopeTraces = 5;

/// Bounded history of (time, value) samples for a single channel.
///
/// Times must be added in non-decreasing order. When the buffer is full the
/// OLDEST half is thinned (keeping each block's minimum and maximum, so
/// peaks survive) instead of being discarded. The recorded timeline
/// therefore never gets a hole at the left edge of the scope: older data just
/// becomes coarser.
class TraceBuffer {
  TraceBuffer({this.capacity = 80000}) : assert(capacity > 3);

  final int capacity;
  final List<double> _t = <double>[];
  final List<double> _v = <double>[];

  int get length => _t.length;

  /// How many samples at the front of the buffer are min/max summaries
  /// (thinned) instead of raw samples. Summary points are only the extremes
  /// of a time bin, so a renderer must NOT join them with straight lines when
  /// they are denser than one per pixel: it should draw them as a vertical
  /// min..max bar per pixel column.
  int get thinnedCount => _thinned;
  int _thinned = 0;
  bool get isEmpty => _t.isEmpty;

  double timeAt(int index) => _t[index];
  double valueAt(int index) => _v[index];

  double? get lastTime => _t.isEmpty ? null : _t.last;
  double? get lastValue => _v.isEmpty ? null : _v.last;
  double? get firstTime => _t.isEmpty ? null : _t.first;

  void add(double t, double v) {
    if (!t.isFinite || !v.isFinite) return;
    if (_t.isNotEmpty && t < _t.last) return; // out-of-order: ignore
    _t.add(t);
    _v.add(v);
    if (_t.length > capacity) _thinOldestHalf();
  }

  /// Replaces the oldest half of the samples by a min/max summary with half
  /// as many points (each block of four samples becomes its min and max, in
  /// time order). Newer samples are untouched.
  void _thinOldestHalf() {
    final oldCount = (_t.length ~/ 2) & ~3; // whole blocks of four
    if (oldCount < 4) return;
    var write = 0;
    for (var i = 0; i < oldCount; i += 4) {
      var lo = i, hi = i;
      for (var k = i + 1; k < i + 4; k++) {
        if (_v[k] < _v[lo]) lo = k;
        if (_v[k] > _v[hi]) hi = k;
      }
      final first = lo < hi ? lo : hi;
      final second = lo < hi ? hi : lo;
      _t[write] = _t[first];
      _v[write] = _v[first];
      write++;
      if (second != first) {
        _t[write] = _t[second];
        _v[write] = _v[second];
        write++;
      }
    }
    _t.removeRange(write, oldCount);
    _v.removeRange(write, oldCount);
    _thinned = write;
  }

  void clear() {
    _t.clear();
    _v.clear();
    _thinned = 0;
  }

  /// First index whose time is >= [t] (== length when none).
  int lowerBound(double t) {
    var lo = 0;
    var hi = _t.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_t[mid] < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Linearly interpolated value at time [t], or null when [t] lies outside
  /// the recorded span.
  double? valueAtTime(double t) {
    if (_t.isEmpty || t < _t.first || t > _t.last) return null;
    final i = lowerBound(t);
    if (i >= _t.length) return _v.last;
    if (i == 0 || _t[i] == t) return _v[i];
    final t0 = _t[i - 1];
    final t1 = _t[i];
    if (t1 <= t0) return _v[i];
    final f = (t - t0) / (t1 - t0);
    return _v[i - 1] + (_v[i] - _v[i - 1]) * f;
  }
}

enum ScopeQuantityKind {
  /// V(pin 0) - V(pin 1) of a component.
  voltageAcross,

  /// Voltage of one component pin relative to ground.
  pinVoltage,

  /// Voltage of a wire's net relative to ground.
  wireVoltage,

  /// Primary current through a component or a wire.
  current,
}

/// What a scope channel measures.
class ScopeQuantity {
  const ScopeQuantity(this.kind, [this.pin = 0]);

  static const ScopeQuantity across = ScopeQuantity(
    ScopeQuantityKind.voltageAcross,
  );
  static const ScopeQuantity wireVoltage = ScopeQuantity(
    ScopeQuantityKind.wireVoltage,
  );
  static const ScopeQuantity current = ScopeQuantity(ScopeQuantityKind.current);
  static ScopeQuantity pinVoltage(int pin) =>
      ScopeQuantity(ScopeQuantityKind.pinVoltage, pin);

  final ScopeQuantityKind kind;

  /// Pin index for [ScopeQuantityKind.pinVoltage].
  final int pin;

  bool get isCurrent => kind == ScopeQuantityKind.current;
  String get unit => isCurrent ? 'A' : 'V';

  /// Short channel suffix, e.g. "V", "V(p2)", "I".
  String get label {
    switch (kind) {
      case ScopeQuantityKind.voltageAcross:
      case ScopeQuantityKind.wireVoltage:
        return 'V';
      case ScopeQuantityKind.pinVoltage:
        return 'V(p${pin + 1})';
      case ScopeQuantityKind.current:
        return 'I';
    }
  }

  /// Longer description for menus.
  String get description {
    switch (kind) {
      case ScopeQuantityKind.voltageAcross:
        return 'Voltage across (pin 1 - pin 2)';
      case ScopeQuantityKind.wireVoltage:
        return 'Voltage (to ground)';
      case ScopeQuantityKind.pinVoltage:
        return 'Voltage at pin ${pin + 1} (to ground)';
      case ScopeQuantityKind.current:
        return 'Current';
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ScopeQuantity && other.kind == kind && other.pin == pin;

  @override
  int get hashCode => Object.hash(kind, pin);
}

/// One scope channel bound to a component or a wire.
class ScopeTrace {
  ScopeTrace({
    required this.id,
    required this.targetId,
    required this.isWire,
    required this.quantity,
    required this.colorSlot,
    int capacity = 80000,
  }) : buffer = TraceBuffer(capacity: capacity);

  final int id;

  /// Component id, or wire id when [isWire].
  final String targetId;
  final bool isWire;

  ScopeQuantity quantity;

  /// Index into the scope colour palette; stable for the trace's lifetime.
  final int colorSlot;

  final TraceBuffer buffer;

  String get unit => quantity.unit;
}

/// Summary measurements over a time window.
class TraceStats {
  const TraceStats({
    required this.min,
    required this.max,
    required this.mean,
    required this.rms,
    required this.last,
    this.frequency,
    this.duty,
  });

  final double min;
  final double max;
  final double mean;
  final double rms;
  final double last;

  /// Hz, estimated from hysteresis-qualified rising crossings of the mean.
  final double? frequency;

  /// Fraction (0..1) of time spent above the mean level.
  final double? duty;

  double get peakToPeak => max - min;
  double? get period =>
      (frequency == null || frequency! <= 0) ? null : 1.0 / frequency!;
}

/// Computes [TraceStats] for samples with time in [t0, t1]. Returns null when
/// fewer than two samples fall inside the window.
TraceStats? computeTraceStats(TraceBuffer buffer, double t0, double t1) {
  if (buffer.length < 2) return null;
  final start = buffer.lowerBound(t0);
  var end = buffer.lowerBound(t1);
  if (end < buffer.length && buffer.timeAt(end) <= t1) end++;
  if (end - start < 2) return null;

  var lo = double.infinity;
  var hi = double.negativeInfinity;
  var weightedSum = 0.0;
  var weightedSquares = 0.0;
  var span = 0.0;

  for (var i = start; i < end; i++) {
    final v = buffer.valueAt(i);
    if (v < lo) lo = v;
    if (v > hi) hi = v;
    if (i + 1 < end) {
      final dt = buffer.timeAt(i + 1) - buffer.timeAt(i);
      // Trapezoidal weighting keeps the integrals correct for the unevenly
      // spaced samples produced when the engine adapts sample density.
      final v1 = buffer.valueAt(i + 1);
      weightedSum += 0.5 * (v + v1) * dt;
      weightedSquares += 0.5 * (v * v + v1 * v1) * dt;
      span += dt;
    }
  }

  if (span <= 0) return null;
  final mean = weightedSum / span;
  final rms = math.sqrt(math.max(0.0, weightedSquares / span));
  final vpp = hi - lo;

  double? frequency;
  double? duty;
  // Ignore ripple that is negligible compared with the signal's magnitude.
  final scale = math.max(hi.abs(), lo.abs());
  if (vpp > 1e-9 && vpp > scale * 1e-3) {
    final upper = mean + 0.1 * vpp;
    final lower = mean - 0.1 * vpp;
    var high = buffer.valueAt(start) > mean;
    final rises = <double>[];
    var above = 0.0;

    for (var i = start; i < end; i++) {
      final v = buffer.valueAt(i);
      if (!high && v > upper) {
        high = true;
        rises.add(buffer.timeAt(i));
      } else if (high && v < lower) {
        high = false;
      }
      if (i + 1 < end && v > mean) {
        above += buffer.timeAt(i + 1) - buffer.timeAt(i);
      }
    }

    duty = (above / span).clamp(0.0, 1.0).toDouble();
    if (rises.length >= 2) {
      final periodSpan = rises.last - rises.first;
      if (periodSpan > 0) {
        frequency = (rises.length - 1) / periodSpan;
      }
    }
  }

  return TraceStats(
    min: lo,
    max: hi,
    mean: mean,
    rms: rms,
    last: buffer.valueAt(end - 1),
    frequency: frequency,
    duty: duty,
  );
}

/// Rounds [value] up to the next "nice" 1-2-5 step (…, 0.1, 0.2, 0.5, 1, 2,
/// 5, 10, …). Non-positive or non-finite input returns 1.
double niceCeil125(double value) {
  if (!value.isFinite || value <= 0) return 1.0;
  final exponent = (math.log(value) / math.ln10).floor();
  final base = math.pow(10.0, exponent).toDouble();
  final fraction = value / base;
  final double nice;
  if (fraction <= 1.0 + 1e-9) {
    nice = 1.0;
  } else if (fraction <= 2.0 + 1e-9) {
    nice = 2.0;
  } else if (fraction <= 5.0 + 1e-9) {
    nice = 5.0;
  } else {
    nice = 10.0;
  }
  return nice * base;
}

/// Standard time/div ladder used by the scope (seconds per division).
const List<double> kTimePerDivSteps = <double>[
  1e-10,
  2e-10,
  5e-10,
  1e-9,
  2e-9,
  5e-9,
  1e-8,
  2e-8,
  5e-8,
  1e-7,
  2e-7,
  5e-7,
  1e-6,
  2e-6,
  5e-6,
  1e-5,
  2e-5,
  5e-5,
  1e-4,
  2e-4,
  5e-4,
  1e-3,
  2e-3,
  5e-3,
  1e-2,
  2e-2,
  5e-2,
  1e-1,
  2e-1,
  5e-1,
  1.0,
  2.0,
  5.0,
  10.0,
];

/// Formats [value] with an SI prefix and [unit], e.g. 0.0032 V -> "3.20 mV".
String formatEngineering(double value, String unit, {int digits = 3}) {
  if (!value.isFinite) return '-- $unit';
  final a = value.abs();
  if (a == 0) return '0 $unit';
  const prefixes = <int, String>{
    -12: 'p',
    -9: 'n',
    -6: 'µ',
    -3: 'm',
    0: '',
    3: 'k',
    6: 'M',
    9: 'G',
  };
  var exp3 = ((math.log(a) / math.ln10) / 3).floor() * 3;
  exp3 = exp3.clamp(-12, 9).toInt();
  final scaled = value / math.pow(10.0, exp3);
  // Choose decimals so that `digits` significant figures are shown.
  final magnitude = scaled.abs();
  final intDigits = magnitude >= 100
      ? 3
      : magnitude >= 10
      ? 2
      : 1;
  final decimals = math.max(0, digits - intDigits);
  return '${scaled.toStringAsFixed(decimals)} ${prefixes[exp3]}$unit';
}

/// Formats a duration in seconds compactly (e.g. "2 ms", "500 µs", "1.5 s").
String formatSeconds(double seconds, {int digits = 3}) =>
    formatEngineering(seconds, 's', digits: digits);

/// Formats a frequency in Hz.
String formatHertz(double hz) => formatEngineering(hz, 'Hz');
