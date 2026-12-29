import 'dart:math' as math;

/// A sinusoidal quantity: amplitude and phase as a complex number.
class Phasor {
  const Phasor(this.re, this.im);
  final double re, im;

  double get magnitude => math.sqrt(re * re + im * im);
  double get phaseDegrees => math.atan2(im, re) * 180 / math.pi;
  double get decibels => 20 * math.log(magnitude) / math.ln10;

  Phasor operator -(Phasor o) => Phasor(re - o.re, im - o.im);
  Phasor operator /(Phasor o) {
    final d = o.re * o.re + o.im * o.im;
    return Phasor((re * o.re + im * o.im) / d, (im * o.re - re * o.im) / d);
  }

  @override
  String toString() => '${magnitude.toStringAsPrecision(5)} at ${phaseDegrees.toStringAsFixed(2)} deg';
}

/// Node voltages over a frequency sweep, for an input of amplitude 1.
class AcSweep {
  AcSweep(this.frequencies, this._nodes);

  final List<double> frequencies;
  final List<List<Phasor>> _nodes; // per frequency, ground not stored

  Phasor voltage(int node, int i) => node == 0 ? const Phasor(0, 0) : _nodes[i][node - 1];

  /// Gain from the input (amplitude 1) to [node], in dB and degrees: the two
  /// curves of a Bode plot.
  List<double> gainDb(int node) => [for (var i = 0; i < frequencies.length; i++) voltage(node, i).decibels];
  List<double> phaseDegrees(int node) => [for (var i = 0; i < frequencies.length; i++) voltage(node, i).phaseDegrees];
}

/// Frequencies spaced evenly on a logarithmic axis, both ends included.
List<double> logSweep(double from, double to, {int pointsPerDecade = 20}) {
  if (!(from > 0) || !(to >= from) || pointsPerDecade < 1) {
    throw ArgumentError('A sweep needs 0 < from <= to and at least one point per decade.');
  }
  final decades = math.log(to / from) / math.ln10;
  final n = math.max(1, (decades * pointsPerDecade).ceil());
  return [for (var i = 0; i <= n; i++) from * math.pow(to / from, i / n)];
}
